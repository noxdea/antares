# frozen_string_literal: true

require "json"
require_relative "tm_language_plist"
require_relative "tm_language_regexp"
require_relative "tm_language_selector"
require_relative "tm_language_lexer"

module Antares
  module Grammar
    MAX_BYTES = 2 * 1024 * 1024
    MAX_DEPTH = 64
    MAX_RULES = 10_000
    MAX_REGEX_BYTES = 65_536
    BACK_REFERENCE = /\\(\d+)/
    # TextMate matches one line at a time: \A holds only on the document's first
    # line, and \G only where the latest begin match ended. Where an anchor does
    # not hold, it is compiled to a noncharacter that never matches.
    class Pattern
      attr_reader :positional

      def initialize(source)
        translated = TMLanguageRegexp.new(source)
        @source = translated.regexp.source
        @behind = translated.behind
        @negative = translated.negative
        escapes = @source.scan(/\\./m)
        @first_line_only = escapes.include?("\\A")
        @positional = escapes.include?("\\G")
        @regexps = [translated.regexp]
      end

      def match(line, position, first_line, anchored)
        while position <= line.length
          variant = (@first_line_only && !first_line ? 1 : 0) | (@positional && !anchored ? 2 : 0)
          matching = (@regexps[variant] ||= without_anchors(variant)).match(line, position)
          return matching unless @behind && matching
          return matching if @behind.match?(line[0...matching.begin(0)]) != @negative

          position = matching.begin(0) + 1
          anchored = false
        end
      end

      private

      def without_anchors(variant)
        inactive = [("\\A" if variant.anybits?(1)), ("\\G" if variant.anybits?(2))]
        TMLanguageRegexp.compile(@source.gsub(/\\./m) { |escape| inactive.include?(escape) ? "\\uFFFF" : escape })
      end
    end

    Capture = Struct.new(:scope, :token, :content_scope, :content_token, :patterns, keyword_init: true)
    MatchRule = Struct.new(:regexp, :scope, :token, :captures, keyword_init: true)
    # The end expression of a rule with line_condition is a "while" expression:
    # each following line must match it for the rule to stay open.
    BeginRule = Struct.new(:regexp, :end_source, :ending, :dynamic_end, :line_condition, :scope, :token,
      :content_scope, :content_token, :begin_captures, :end_captures, :patterns, :apply_end_last,
      keyword_init: true)
    IncludeRule = Struct.new(:scope_name, :name, :definition, :repository, keyword_init: true)
    GroupRule = Struct.new(:patterns, keyword_init: true)
    Injection = Struct.new(:priority, :matcher, :patterns, keyword_init: true)
    Definition = Struct.new(:scope_name, :tag, :patterns, :repository, :injections, :selector, :library, keyword_init: true)

    # The rules visible to an include. A nested repository hides outer names.
    class Repository
      attr_reader :rules

      def initialize(parent = nil)
        @parent = parent
        @rules = {}
      end

      def [](name) = @rules[name] || @parent&.[](name)
    end

    # The grammars that a grammar can include by scope name, read when needed.
    class Library
      def initialize(sources)
        @sources = sources
        @definitions = {}
      end

      def include?(scope_name)
        @definitions.key?(scope_name) ? !@definitions[scope_name].nil? : !@sources.nil? && !@sources[scope_name].nil?
      end

      def add(definition) = @definitions[definition.scope_name] = definition

      def [](scope_name)
        @definitions.fetch(scope_name) do
          path = @sources && @sources[scope_name]
          @definitions[scope_name] = path && Grammar.__send__(:load_definition, path, self)
        end
      end
    end

    class UniqueHash < Hash
      def []=(key, value)
        raise GrammarError, "duplicate JSON object key #{key.inspect}" if key?(key)

        super
      end
    end
    private_constant :UniqueHash

    module_function

    # grammars is a Hash or a Proc that gives the path of a further grammar for
    # its scope name, or nil.
    def load_tmlanguage(path, grammars: nil, injections: [])
      raise ArgumentError, "grammars must be a Hash or a Proc" unless grammars.nil? || grammars.is_a?(Hash) || grammars.is_a?(Proc)

      library = Library.new(grammars)
      definition = load_definition(path, library)
      library.add(definition)
      injected = injections.flat_map do |injection|
        source = load_definition(injection, library)
        raise GrammarError, "#{source.scope_name} has no injectionSelector" unless source.selector

        injections_for(source.selector, source.patterns)
      end
      definition.injections = (definition.injections + injected).sort_by.with_index { |item, index| [item.priority, index] }.freeze
      TMLanguageLexer.build(definition)
    end

    def load_definition(path, library)
      raise ArgumentError, "path must be a String" unless path.is_a?(String) && !path.include?("\0")

      source = File.open(path, "rb") do |file|
        raise GrammarError, "tmLanguage must be a regular file" unless file.stat.file?
        raise ResourceLimitError, "tmLanguage exceeds #{MAX_BYTES} bytes" if file.stat.size > MAX_BYTES

        file.read(MAX_BYTES + 1) || "".b
      end
      raise ResourceLimitError, "tmLanguage exceeds #{MAX_BYTES} bytes" if source.bytesize > MAX_BYTES
      source = source.delete_prefix("\xEF\xBB\xBF".b).force_encoding(Encoding::UTF_8)
      raise GrammarError, "tmLanguage must be valid UTF-8" unless source.valid_encoding?

      Compiler.new(library).compile(parse(source))
    rescue SystemCallError => error
      raise GrammarError, "cannot read tmLanguage: #{error.message}"
    end

    def injections_for(selector, patterns)
      TMLanguageSelector.parse(selector).map do |priority, matcher|
        Injection.new(priority: priority, matcher: matcher, patterns: patterns).freeze
      end
    end

    def parse(source)
      case source.lstrip.getbyte(0)
      when 123
        JSON.parse(source, max_nesting: MAX_DEPTH, object_class: UniqueHash,
          allow_duplicate_key: false)
      when 60
        TMLanguagePlist.parse(source, max_depth: MAX_DEPTH)
      else
        raise GrammarError, "tmLanguage must be JSON or XML plist"
      end
    rescue JSON::ParserError => error
      raise GrammarError, "invalid tmLanguage JSON: #{error.message.byteslice(0, 256)}"
    end

    def token_for_scope(scope)
      # The innermost scope with a token type wins, as it would in a theme.
      scope.downcase.split.reverse_each do |name|
        token = token_for_name(name)
        return token if token
      end
      nil
    end

    def token_for_name(name)
      case name
      when /\Ainvalid(?:\.|\z)/ then Rouge::Token::Tokens::Error
      when /\Acomment(?:\.|\z)/ then Rouge::Token::Tokens::Comment
      when /\A(?:string\.)?(?:regexp|regex)(?:\.|\z)/ then Rouge::Token::Tokens::Literal::String::Regex
      when /\Aconstant\.character\.escape(?:\.|\z)/ then Rouge::Token::Tokens::Literal::String::Escape
      when /\Astring(?:\.|\z)/ then Rouge::Token::Tokens::Literal::String
      when /\Aconstant\.numeric(?:\.|\z)/ then Rouge::Token::Tokens::Literal::Number
      when /\Aconstant\.language(?:\.|\z)/ then Rouge::Token::Tokens::Keyword::Constant
      when /\Akeyword(?:\.|\z)/ then Rouge::Token::Tokens::Keyword
      when /\Astorage\.type(?:\.|\z)/ then Rouge::Token::Tokens::Keyword::Type
      when /\Astorage(?:\.|\z)/ then Rouge::Token::Tokens::Keyword::Declaration
      when /\Aentity\.name\.function(?:\.|\z)/ then Rouge::Token::Tokens::Name::Function
      when /\A(?:entity\.name\.(?:class|type)|support\.class)(?:\.|\z)/ then Rouge::Token::Tokens::Name::Class
      when /\Aentity\.other\.attribute-name(?:\.|\z)/ then Rouge::Token::Tokens::Name::Attribute
      when /\Asupport\.function(?:\.|\z)/ then Rouge::Token::Tokens::Name::Builtin
      when /\Avariable(?:\.|\z)/ then Rouge::Token::Tokens::Name::Variable
      when /\Apunctuation(?:\.|\z)/ then Rouge::Token::Tokens::Punctuation
      when /\Amarkup\.heading(?:\.|\z)/ then Rouge::Token::Tokens::Generic::Heading
      when /\Amarkup\.bold(?:\.|\z)/ then Rouge::Token::Tokens::Generic::Strong
      when /\Amarkup\.italic(?:\.|\z)/ then Rouge::Token::Tokens::Generic::Emph
      when /\A(?:constant|support\.constant)(?:\.|\z)/ then Rouge::Token::Tokens::Name::Constant
      when /\Aentity\.name(?:\.|\z)/ then Rouge::Token::Tokens::Name
      when /\A(?:source|text|meta\.embedded)(?:\.|\z)/ then Rouge::Token::Tokens::Text
      end
    end

    # Reads the keys that TextMate and VS Code act on and ignores all others.
    class Compiler
      def initialize(library)
        @library = library
        @rule_count = 0
      end

      def compile(value)
        object(value, "tmLanguage root")
        scope = string(value["scopeName"], "scopeName")
        tag = scope.split(".").last.to_s.gsub(/[^a-zA-Z0-9_+.-]/, "_")
        raise GrammarError, "scopeName does not contain a usable lexer tag" if tag.empty?

        @definition = Definition.new(scope_name: scope.freeze, tag: tag.downcase.freeze, library: @library)
        # Some grammars list their selectors.
        @definition.selector = Array(value["injectionSelector"]).join(", ") unless value["injectionSelector"].to_s.empty?
        repository = @definition.repository = compile_repository(value["repository"], nil, 0) || Repository.new
        @definition.patterns = compile_patterns(value.fetch("patterns", []), repository, 0)
        injections = object(value.fetch("injections", {}), "injections")
        @definition.injections = injections.flat_map do |selector, rule|
          Grammar.__send__(:injections_for, selector, [compile_rule(rule, repository, 1)].freeze)
        end
        @definition
      end

      private

      def compile_repository(value, parent, depth)
        return parent if value.nil?

        object(value, "repository")
        Repository.new(parent).tap do |repository|
          value.each do |name, rule|
            rule = {"patterns" => rule} if rule.is_a?(Array)
            repository.rules[name.freeze] = compile_rule(rule, repository, depth + 1)
          end
        end
      end

      def compile_patterns(value, repository, depth)
        raise GrammarError, "patterns must be an Array" unless value.is_a?(Array)
        raise ResourceLimitError, "tmLanguage nesting exceeds #{MAX_DEPTH}" if depth >= MAX_DEPTH

        value.map { |rule| compile_rule(rule, repository, depth + 1) }.freeze
      end

      def compile_rule(value, repository, depth)
        object(value, "grammar rule")
        raise ResourceLimitError, "tmLanguage nesting exceeds #{MAX_DEPTH}" if depth > MAX_DEPTH
        @rule_count += 1
        raise ResourceLimitError, "tmLanguage exceeds #{MAX_RULES} rules" if @rule_count > MAX_RULES
        return compile_match(value, repository, depth) unless [nil, ""].include?(value["match"])

        repository = compile_repository(value["repository"], repository, depth)
        return compile_begin(value, repository, depth) if value.key?("begin")
        return compile_include(value, repository) if value.key?("include") && !value.key?("patterns")

        GroupRule.new(patterns: compile_patterns(value.fetch("patterns", []), repository, depth)).freeze
      end

      def compile_include(value, repository)
        target = string(value["include"], "include")
        scope_name, name = target.split("#", 2)
        IncludeRule.new(scope_name: scope_name.to_s.freeze, name: name.freeze,
          definition: @definition, repository: repository).freeze
      end

      def compile_match(value, repository, depth)
        MatchRule.new(regexp: compile_regexp(value["match"], "match"), scope: value["name"],
          token: optional_token(value["name"]),
          captures: compile_captures(value["captures"], repository, depth)).freeze
      end

      def compile_begin(value, repository, depth)
        regexp = compile_regexp(value["begin"], "begin")
        field = [nil, ""].include?(value["while"]) ? "end" : "while"
        # A rule without an end closes at once.
        ending = value[field] || ""
        raise GrammarError, "#{field} must be a String" unless ending.is_a?(String)

        dynamic = ending.match?(BACK_REFERENCE)
        shared = value["captures"]
        BeginRule.new(regexp: regexp, end_source: ending.freeze,
          ending: compile_regexp(dynamic ? ending.gsub(BACK_REFERENCE, "x") : ending, field),
          dynamic_end: dynamic, line_condition: field == "while",
          scope: value["name"], token: optional_token(value["name"]),
          content_scope: value["contentName"], content_token: optional_token(value["contentName"]),
          begin_captures: compile_captures(value["beginCaptures"] || shared, repository, depth),
          end_captures: compile_captures(value["#{field}Captures"] || shared, repository, depth),
          patterns: compile_patterns(value.fetch("patterns", []), repository, depth),
          apply_end_last: boolean(value.fetch("applyEndPatternLast", false), "applyEndPatternLast")).freeze
      end

      def compile_captures(value, repository, depth)
        return {}.freeze if value.nil?
        value = value.each_with_index.to_h { |capture, index| [index.to_s, capture] } if value.is_a?(Array)
        object(value, "captures")

        captures = value.filter_map do |index, capture|
          next unless index.match?(/\A\d{1,3}\z/) && capture.is_a?(Hash)

          scoped = compile_repository(capture["repository"], repository, depth)
          patterns = compile_patterns(capture["patterns"], scoped, depth) if capture.key?("patterns")
          [Integer(index, 10), Capture.new(scope: capture["name"], token: optional_token(capture["name"]),
            content_scope: capture["contentName"], content_token: optional_token(capture["contentName"]),
            patterns: patterns).freeze]
        end
        captures.sort_by(&:first).to_h.freeze
      end

      def compile_regexp(value, field)
        raise GrammarError, "#{field} must be a String" unless value.is_a?(String)
        raise ResourceLimitError, "#{field} regex exceeds #{MAX_REGEX_BYTES} bytes" if value.bytesize > MAX_REGEX_BYTES

        Pattern.new(value)
      rescue RegexpError => error
        raise GrammarError, "invalid #{field} regex: #{error.message.byteslice(0, 256).scrub("")}"
      end

      def optional_token(value)
        return if value.nil?
        raise GrammarError, "scope name must be a String" unless value.is_a?(String)

        value.include?("$") ? :matched : Grammar.__send__(:token_for_scope, value)
      end

      def object(value, name)
        raise GrammarError, "#{name} must be an object" unless value.is_a?(Hash) && value.keys.all? { |key| key.is_a?(String) }

        value
      end

      def string(value, name)
        raise GrammarError, "#{name} must be a nonempty String" unless value.is_a?(String) && !value.empty?

        value
      end

      def boolean(value, name)
        raise GrammarError, "#{name} must be true or false" unless [true, false, 0, 1].include?(value)

        [true, 1].include?(value)
      end
    end
    private_constant :Compiler
    private_class_method :load_definition, :injections_for, :parse, :token_for_scope, :token_for_name
  end
end
