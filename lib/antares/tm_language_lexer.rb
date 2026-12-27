# frozen_string_literal: true

require "timeout"

module Antares
  class TMLanguageLexer < Rouge::Lexer
    MAX_SOURCE_BYTES = 8 * 1024 * 1024
    MAX_SECONDS = 0.2
    MAX_INCLUDE_DEPTH = 64
    MAX_CONTEXT_DEPTH = 256
    MAX_NULL_STEPS = 32
    Context = Struct.new(:rule, :patterns, :ending, :token, :scopes, :delimiter_token, :delimiter_scopes,
      :entered, :anchor, :begins_after_line, :injections, keyword_init: true)

    # Emits a line in order. Nothing is emitted twice, so a capture that reaches
    # beyond its match keeps its type.
    class Row
      def initialize(line, &emit)
        @line = line
        @position = 0
        @length = line.chomp.length + 1
        @emit = emit
      end

      def produce(token, finish)
        return if finish <= @position

        text = finish >= @length ? @line[@position..] : @line[@position...finish]
        @position = finish
        @emit.call(token, text) unless text.empty?
      end
    end

    class << self
      attr_reader :definition

      def build(definition)
        Class.new(self).tap do |lexer|
          lexer.instance_variable_set(:@definition, definition)
          lexer.define_singleton_method(:tag) { definition.tag }
        end.new
      end
    end

    def initialize(options = {})
      super
      @max_source_bytes = Integer(self.options.fetch("max_bytes", MAX_SOURCE_BYTES))
      @max_seconds = Float(self.options.fetch("max_seconds", MAX_SECONDS))
      raise ArgumentError, "max_bytes must be positive" unless @max_source_bytes.positive?
      raise ArgumentError, "max_seconds must be positive and finite" unless @max_seconds.positive? && @max_seconds.finite?
    rescue ArgumentError, TypeError
      raise ArgumentError, "invalid tmLanguage lexer limits"
    end

    def reset!
      @expanded = {}
      @endings = {}
      @names = {}
    end

    def stream_tokens(source, &emit)
      raise ResourceLimitError, "source exceeds #{@max_source_bytes} bytes" if source.bytesize > @max_source_bytes

      Timeout.timeout(@max_seconds, ResourceLimitError) { tokenize(source, &emit) }
    end

    private

    def tokenize(source, &emit)
      definition = self.class.definition
      contexts = [Context.new(patterns: definition.patterns, token: Rouge::Token::Tokens::Text,
        scopes: [definition.scope_name], delimiter_scopes: [definition.scope_name])]
      source.each_line.with_index do |line, index|
        contexts.each { |context| context.entered = context.anchor = nil }
        text = "#{line.chomp}\n"
        row = Row.new(line, &emit)
        position, anchor = continue_rules(text, contexts, index.zero?, row)
        scan(text, position, contexts, anchor, index.zero?, 0, row)
      end
    end

    # Closes the open rules whose "while" expression does not match this line.
    def continue_rules(line, contexts, first_line, row)
      position = 0
      anchor = 0 if contexts.last.begins_after_line
      contexts.each_with_index do |context, index|
        next unless context.rule&.line_condition

        matching = context.ending.match(line, position, first_line, position == anchor)
        unless matching
          contexts.slice!(index..)
          break
        end
        row.produce(context.token, matching.begin(0))
        emit_captures(line, matching, context.token, context.scopes, context.rule.end_captures, first_line, 0, row)
        row.produce(context.token, matching.end(0))
        position = anchor = matching.end(0)
      end
      [position, anchor]
    end

    # Tokenizes line from position to its end, leaving open begin rules in contexts.
    def scan(line, position, contexts, anchor, first_line, depth, row)
      matches = {}.compare_by_identity
      loop do
        context = contexts.last
        rule, matching = next_match(context, line, position, first_line, position == anchor, matches)
        break unless matching

        start = matching.begin(0)
        finish = matching.end(0)
        row.produce(context.token, start)
        stuck = finish <= position
        if rule == :end
          emit_captures(line, matching, context.delimiter_token, context.delimiter_scopes,
            context.rule.end_captures, first_line, depth, row)
          row.produce(context.delimiter_token, finish)
          contexts.pop
          anchor = context.anchor
          if stuck && context.entered == position
            contexts << context
            break
          end
        else
          name = filled(rule.scope, matching)
          token = token_for(name, rule.token) || context.token
          scopes = with_scope(context.scopes, name)
          if rule.is_a?(Grammar::MatchRule)
            emit_captures(line, matching, token, scopes, rule.captures, first_line, depth, row)
            row.produce(token, finish)
            if stuck
              contexts.pop if contexts.length > 1
              break
            end
          else
            raise ResourceLimitError, "grammar context nesting exceeds #{MAX_CONTEXT_DEPTH}" if contexts.length >= MAX_CONTEXT_DEPTH

            emit_captures(line, matching, token, scopes, rule.begin_captures, first_line, depth, row)
            row.produce(token, finish)
            repeated = stuck && contexts.reverse_each.take_while { |open| open.entered == position }.any? { |open| open.rule.equal?(rule) }
            break if repeated

            content_name = filled(rule.content_scope, matching)
            contexts << Context.new(rule: rule, patterns: rule.patterns, ending: end_pattern(rule, matching),
              token: token_for(content_name, rule.content_token) || token, scopes: with_scope(scopes, content_name),
              delimiter_token: token, delimiter_scopes: scopes,
              entered: position, anchor: anchor, begins_after_line: finish == line.length)
            anchor = finish
          end
        end
        position = finish if finish > position
      end
      row.produce(contexts.last.token, line.length)
    end

    # A name can hold matched text: "$1" or "${1:/downcase}".
    def filled(name, matching)
      return name unless name&.include?("$")

      name.gsub(/\$(\d+)|\$\{(\d+):\/(downcase|upcase)\}/) do |reference|
        change = $3
        text = matching[($1 || $2).to_i]&.sub(/\A\.+/, "")
        next reference unless text

        change ? text.public_send(change) : text
      end
    end

    # The token type of a name that was only complete after a match.
    def token_for(name, token)
      return token unless token == :matched

      @names.fetch(name) { @names[name] = Grammar.__send__(:token_for_scope, name) }
    end

    def with_scope(scopes, name)
      name && !name.empty? ? scopes + name.split : scopes
    end

    def next_match(context, line, position, first_line, anchored, matches)
      rule, matching = next_rule(expanded(context.patterns), line, position, first_line, anchored, matches)
      unless context.ending.nil? || context.rule.line_condition
        ending = context.ending.match(line, position, first_line, anchored)
        if ending && (!matching || ending.begin(0) < matching.begin(0) ||
            (ending.begin(0) == matching.begin(0) && !context.rule.apply_end_last))
          rule = :end
          matching = ending
        end
      end
      return [rule, matching] if self.class.definition.injections.empty?

      injected_rule, injected, priority = next_injection(context, line, position, first_line, anchored, matches)
      if injected && (!matching || injected.begin(0) < matching.begin(0) ||
          (priority == -1 && injected.begin(0) == matching.begin(0)))
        return [injected_rule, injected]
      end

      [rule, matching]
    end

    def next_injection(context, line, position, first_line, anchored, matches)
      context.injections ||= self.class.definition.injections.select { |injection| injection.matcher.call(context.scopes) }
      best = nil
      context.injections.each do |injection|
        rule, matching = next_rule(expanded(injection.patterns), line, position, first_line, anchored, matches)
        next unless matching && (best.nil? || matching.begin(0) < best[1].begin(0))

        best = [rule, matching, injection.priority]
        break if matching.begin(0) == position
      end
      best
    end

    # A match found from an earlier position is still the next one until the
    # scan passes it, unless its expression depends on the position itself.
    def next_rule(patterns, line, position, first_line, anchored, matches)
      selected_rule = selected_match = nil
      patterns.each do |rule|
        matching = matches[rule]
        if matching.nil? || (matching && matching.begin(0) < position)
          matching = rule.regexp.match(line, position, first_line, anchored) || false
          matches[rule] = matching unless rule.regexp.positional
        end
        next unless matching
        next if selected_match && selected_match.begin(0) <= matching.begin(0)

        selected_rule = rule
        selected_match = matching
        break if matching.begin(0) == position
      end
      [selected_rule, selected_match]
    end

    def expanded(patterns)
      @expanded[patterns.object_id] ||= begin
        count = [0]
        expand_patterns(patterns, {patterns.object_id => true}, 0, count).freeze
      end
    end

    def expand_patterns(patterns, active, depth, count)
      raise ResourceLimitError, "grammar include nesting exceeds #{MAX_INCLUDE_DEPTH}" if depth >= MAX_INCLUDE_DEPTH

      patterns.flat_map { |rule| expand_rule(rule, active, depth, count) }
    end

    def expand_rule(rule, active, depth, count)
      rule = included(rule) if rule.is_a?(Grammar::IncludeRule)
      return [] if rule.nil?

      patterns = rule.is_a?(Array) ? rule : (rule.patterns if rule.is_a?(Grammar::GroupRule))
      if patterns
        return [] if active[patterns.object_id]

        return expand_patterns(patterns, active.merge(patterns.object_id => true), depth + 1, count)
      end
      return [] if rule.is_a?(Grammar::BeginRule) && missing_patterns?(rule.patterns)

      count[0] += 1
      raise ResourceLimitError, "expanded grammar exceeds #{Grammar::MAX_RULES} rules" if count[0] > Grammar::MAX_RULES

      [rule]
    end

    # The patterns or the rule that an include refers to, nil if there is none.
    def included(rule)
      seen = 0
      while rule.is_a?(Grammar::IncludeRule)
        raise ResourceLimitError, "grammar include nesting exceeds #{MAX_INCLUDE_DEPTH}" if (seen += 1) > MAX_INCLUDE_DEPTH

        rule = case rule.scope_name
        when "" then rule.repository[rule.name]
        when "$self" then rule.definition.patterns
        when "$base" then self.class.definition.patterns
        else
          definition = rule.definition.library[rule.scope_name]
          rule.name ? definition&.repository&.[](rule.name) : definition&.patterns
        end
      end
      rule
    end

    # TextMate drops a rule if none of its patterns can be found, such as one
    # for text in a language whose grammar is not available.
    def missing_patterns?(patterns, active = {})
      return false if patterns.empty? || active[patterns.object_id]

      active = active.merge(patterns.object_id => true)
      patterns.all? do |rule|
        if rule.is_a?(Grammar::IncludeRule)
          # Another grammar is only read when the text needs it.
          external = rule.name.nil? && !["$self", "$base"].include?(rule.scope_name)
          next !rule.definition.library.include?(rule.scope_name) if external

          rule = included(rule)
        end
        rule.nil? || ((rule.is_a?(Grammar::GroupRule) || rule.is_a?(Grammar::BeginRule)) && missing_patterns?(rule.patterns, active))
      end
    end

    def end_pattern(rule, matching)
      return rule.ending unless rule.dynamic_end

      source = rule.end_source.gsub(Grammar::BACK_REFERENCE) do
        matching[$1.to_i].to_s.gsub(/[\\|(\[{}\]).?*+^$]/) { |character| "\\#{character}" }
      end
      @endings[source] ||= begin
        raise ResourceLimitError, "expanded end regex exceeds #{Grammar::MAX_REGEX_BYTES} bytes" if source.bytesize > Grammar::MAX_REGEX_BYTES

        Grammar::Pattern.new(source)
      end
    rescue RegexpError => error
      raise GrammarError, "invalid expanded end regex: #{error.message.byteslice(0, 256).scrub("")}"
    end

    # Captures come in the order of their numbers, so an inner one follows the
    # one around it and takes its type if its own scope has none.
    def emit_captures(line, matching, token, scopes, captures, first_line, depth, row)
      open = []
      captures.each do |index, capture|
        break if index >= matching.size

        start, finish = matching.offset(index)
        next unless start && finish > start
        break if start > matching.end(0)

        row.produce(*open.pop) while open.any? && open.last[1] <= start
        row.produce(open.any? ? open.last[0] : token, start)
        name = filled(capture.scope, matching)
        if capture.patterns
          context = capture_context(capture, name, matching, token, scopes)
          scan_capture(line[0...finish], start, context, first_line, depth, row)
        elsif name
          open << [token_for(name, capture.token) || (open.any? ? open.last[0] : token), finish]
        end
      end
      row.produce(*open.pop) while open.any?
    end

    def capture_context(capture, name, matching, token, scopes)
      content_name = filled(capture.content_scope, matching)
      Context.new(patterns: capture.patterns, scopes: with_scope(with_scope(scopes, name), content_name),
        token: token_for(content_name, capture.content_token) || token_for(name, capture.token) || token)
    end

    def scan_capture(line, start, context, first_line, depth, row)
      raise ResourceLimitError, "grammar capture nesting exceeds #{MAX_INCLUDE_DEPTH}" if depth >= MAX_INCLUDE_DEPTH

      scan(line, start, [context], nil, first_line && start.zero?, depth + 1, row)
    end
  end
end
