# frozen_string_literal: true

require "timeout"

module Antares
  class TMLanguageLexer < Rouge::Lexer
    MAX_SOURCE_BYTES = 8 * 1024 * 1024
    MAX_SECONDS = 0.2
    MAX_INCLUDE_DEPTH = 64
    MAX_CONTEXT_DEPTH = 256
    MAX_NULL_STEPS = 32
    Context = Struct.new(:patterns, :ending, :token, :delimiter_token, :end_captures,
      :apply_end_last, :anchor, :begins_after_line, keyword_init: true)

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
    end

    def stream_tokens(source, &emit)
      raise ResourceLimitError, "source exceeds #{@max_source_bytes} bytes" if source.bytesize > @max_source_bytes

      Timeout.timeout(@max_seconds, ResourceLimitError) { tokenize(source, &emit) }
    end

    private

    def tokenize(source, &emit)
      contexts = [Context.new(patterns: self.class.definition.patterns, token: Rouge::Token::Tokens::Text)]
      source.each_line.with_index do |line, index|
        contexts.each { |context| context.anchor = nil }
        anchor = 0 if contexts.last.begins_after_line
        scan(line, 0, contexts, anchor, index.zero?, 0, &emit)
      end
    end

    # Tokenizes line from position to its end, leaving open begin rules in contexts.
    def scan(line, position, contexts, anchor, first_line, depth, &emit)
      matches = {}.compare_by_identity
      null_steps = 0
      while position < line.length
        context = contexts.last
        ending = context.ending&.match(line, position, first_line, position == anchor)
        rule, matching = next_rule(expanded(context.patterns), line, position, first_line, position == anchor, matches)
        use_ending = ending && (!matching || ending.begin(0) < matching.begin(0) ||
          (ending.begin(0) == matching.begin(0) && !context.apply_end_last))
        found = use_ending ? ending : matching
        unless found
          emit.call(context.token, line[position..])
          break
        end

        before = position
        if found.begin(0) > position
          emit.call(context.token, line[position...found.begin(0)])
          null_steps = 0
        end
        position = found.end(0)
        if use_ending
          emit_match(line, ending, context.delimiter_token, context.end_captures, first_line, depth, &emit)
          contexts.pop
          anchor = context.anchor
        elsif rule.is_a?(Grammar::MatchRule)
          raise GrammarError, "match regex consumed no input" if position == matching.begin(0)

          emit_match(line, matching, rule.token || context.token, rule.captures, first_line, depth, &emit)
        else
          emit_match(line, matching, rule.token || context.token, rule.begin_captures, first_line, depth, &emit)
          raise ResourceLimitError, "grammar context nesting exceeds #{MAX_CONTEXT_DEPTH}" if contexts.length >= MAX_CONTEXT_DEPTH

          contexts << Context.new(patterns: rule.patterns,
            ending: end_pattern(rule, matching),
            token: rule.content_token || rule.token || context.token,
            delimiter_token: rule.token || context.token,
            end_captures: rule.end_captures,
            apply_end_last: rule.apply_end_last,
            anchor: anchor,
            begins_after_line: position == line.length)
          anchor = position
        end
        null_steps = position == before ? null_steps + 1 : 0
        raise GrammarError, "grammar made too many zero-width transitions" if null_steps > MAX_NULL_STEPS
      end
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
        cycle = [false]
        count = [0]
        rules = expand_patterns(patterns, {patterns.object_id => true}, 0, cycle, count).freeze
        raise GrammarError, "recursive include contains no matching rules" if rules.empty? && cycle.first

        rules
      end
    end

    def expand_patterns(patterns, active, depth, cycle, count)
      raise ResourceLimitError, "grammar include nesting exceeds #{MAX_INCLUDE_DEPTH}" if depth >= MAX_INCLUDE_DEPTH

      patterns.flat_map { |rule| expand_rule(rule, active, depth, cycle, count) }
    end

    def expand_rule(rule, active, depth, cycle, count)
      raise ResourceLimitError, "grammar include nesting exceeds #{MAX_INCLUDE_DEPTH}" if depth >= MAX_INCLUDE_DEPTH

      if rule.is_a?(Grammar::MatchRule) || rule.is_a?(Grammar::BeginRule)
        count[0] += 1
        raise ResourceLimitError, "expanded grammar exceeds #{Grammar::MAX_RULES} rules" if count[0] > Grammar::MAX_RULES

        return [rule]
      end
      return expand_patterns(rule.patterns, active, depth + 1, cycle, count) if rule.is_a?(Grammar::GroupRule)

      target = if %w[$self $base].include?(rule.target)
        self.class.definition.patterns
      else
        self.class.definition.repository.fetch(rule.target.delete_prefix("#"))
      end
      target_patterns = target.is_a?(Array) ? target : (target.patterns if target.is_a?(Grammar::GroupRule))
      return expand_rule(target, active, depth + 1, cycle, count) unless target_patterns

      key = target_patterns.object_id
      if active[key]
        cycle[0] = true
        return []
      end
      expand_patterns(target_patterns, active.merge(key => true), depth + 1, cycle, count)
    rescue KeyError
      raise GrammarError, "unknown repository include #{rule.target.inspect}"
    end

    def end_pattern(rule, matching)
      return rule.ending unless rule.dynamic_end

      source = rule.end_source.gsub(/(?<!\\)\\([1-9])/) do
        index = Regexp.last_match(1).to_i
        raise GrammarError, "end capture #{index} does not exist in begin regex" if index >= matching.size

        Regexp.escape(matching[index].to_s)
      end
      raise ResourceLimitError, "expanded end regex exceeds #{Grammar::MAX_REGEX_BYTES} bytes" if source.bytesize > Grammar::MAX_REGEX_BYTES

      Grammar::Pattern.new(source)
    rescue RegexpError, IndexError => error
      raise GrammarError, "invalid expanded end regex: #{error.message.byteslice(0, 256)}"
    end

    def emit_match(line, matching, base_token, captures, first_line, depth)
      first = matching.begin(0)
      last = matching.end(0)
      ranges = captures.flat_map do |index, capture|
        # Published grammars name captures that their expression lacks.
        next [] if index >= matching.size

        start = matching.begin(index)
        finish = matching.end(index)
        next [] unless start && finish > start

        token = capture.token || base_token
        next [[start, finish, token, index]] unless capture.patterns

        capture_ranges(line, start, finish, capture.patterns, token, first_line, depth)
          .map { |range| [*range, index] }
      end
      # Lookahead can capture text beyond the match, which later rules will emit.
      boundaries = ([first, last] + ranges.flat_map { |range| range.first(2) }).uniq.sort
        .select { |boundary| boundary.between?(first, last) }
      boundaries.each_cons(2) do |start, finish|
        range = ranges.select { |candidate| candidate[0] <= start && finish <= candidate[1] }
          .min_by { |candidate| [candidate[1] - candidate[0], -candidate[3]] }
        yield(range ? range[2] : base_token, line[start...finish])
      end
    end

    def capture_ranges(line, start, finish, patterns, token, first_line, depth)
      raise ResourceLimitError, "grammar capture nesting exceeds #{MAX_INCLUDE_DEPTH}" if depth >= MAX_INCLUDE_DEPTH

      ranges = []
      position = start
      scan(line[0...finish], start, [Context.new(patterns: patterns, token: token)], nil, first_line, depth + 1) do |type, text|
        ranges << [position, position += text.length, type]
      end
      ranges
    end
  end
end
