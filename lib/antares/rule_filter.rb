# frozen_string_literal: true

module Antares
  # Rouge tries the rules of a state in order, and most of them cannot match the
  # next character. This leaves those out, and keeps every rule it cannot judge.
  class RuleFilter
    ASCII = (0..127).map(&:chr).join.encode(Encoding::UTF_8).freeze
    # One character that a match has to start with, unless a quantifier follows.
    ATOM = /\\[^a-zA-Z0-9]|\\[sSwWdDhHnrt]|\\p\{\^?\w+\}|\[\^?(?:\\.|[^\[\]\\])+\]|[^\\\[\](){}|?*+^$]/
    FIRST = /\A(#{ATOM})(?!\+?[?*{])/
    LEADING_GROUP = /\A\(((?:\\.|[^\\()\[\]|?*{])+)\)(?![?*{])/
    # Constructs that change how the rest of the expression is written.
    UNSUPPORTED = /\\[cCM]|\(\?[a-wyz]*x/
    # Parts that run over any number of lines: classes such as [^"] or [\s\S], and
    # repeated groups such as (.|\n)*. A dot can do so too, if it matches line breaks.
    FAR_GROUP = /\\n[^()]*\)[*+{]/
    FAR_CLASS = /\[\^(?!(?:\\.|[^\]\\])*?(?:\\n|\n|\\s))(?:\\.|[^\]\\])*\]|\[(?:\\s\\S|\\S\\s|\\w\\W|\\W\\w|\\d\\D|\\D\\d)\]/
    PART = /\\.|\[(?:\\.|\[:\^?\w+:\]|[^\]\\])+\]|\((?:\?(?:<?[=!]|[a-z]*(?:-[a-z]+)?:|<\w+>|[>~(]))?|./m
    LAST_PARENTHESIS = '(?=(\(.*\)))'
    private_constant :PART, :LAST_PARENTHESIS, :ASCII, :ATOM, :FIRST, :LEADING_GROUP, :UNSUPPORTED, :FAR_GROUP, :FAR_CLASS

    def initialize
      @far = {}.compare_by_identity
      @expressions = {}.compare_by_identity
      @quick = {}.compare_by_identity
      @states = {}.compare_by_identity
      @characters = {}.compare_by_identity
    end

    # The state itself, or one of the same name with fewer rules.
    def narrow(state, byte)
      @states[state]&.[](byte) || narrow_state(state, byte)
    end

    # The expressions of a state whose match can depend on text many lines below, each
    # with one for the part before it reads that far, or nil. Without a match of that
    # part, the text below makes no difference.
    def far(state)
      @far.fetch(state) do
        found = state.rules.flat_map do |rule|
          next far(rule) || [] if rule.is_a?(Rouge::RegexLexer::State)

          @expressions[rule.re] ||= far?(rule.re) ? [[rule.re, near(rule.re)].freeze].freeze : [].freeze
        end
        found = found.empty? ? nil : found.uniq.freeze
        state.name.is_a?(Symbol) ? @far[state] = found : found
      end
    end

    private

    def far?(regexp)
      source = regexp.source
      return true if source.match?(FAR_CLASS) || source.gsub(/\[(?:\\.|[^\]\\])*\]/, "").match?(FAR_GROUP)
      return false unless regexp.options.anybits?(Regexp::MULTILINE) || source.match?(/\(\?[a-z]*m/)

      source.gsub(/\\./m, "").gsub(/\[[^\]]*\]/, "").include?(".")
    end

    def near(regexp)
      source = regexp.source
      return if regexp.options.anybits?(Regexp::EXTENDED) || source.match?(UNSUPPORTED)

      groups = []
      multiline = regexp.options.anybits?(Regexp::MULTILINE) || source.match?(/\(\?[a-z]*m/)
      cut = nil
      source.scan(PART) do |part|
        start = Regexp.last_match.begin(0)
        case part
        when /\A\(/ then groups << [start, part]
        when ")" then groups.pop
        end
        break cut = start if part.match?(FAR_CLASS) || part == "\\n" || (part == "." && multiline)
      end
      # What comes before the innermost place that every match has to pass.
      groups.each_with_index do |(start, opening), index|
        next if passed?(source, start, opening)

        cut = start
        groups = groups.first(index)
        break
      end
      Regexp.new(source[0...cut] + ")" * groups.length, regexp.options) if cut && !alternatives?(source)
    rescue RegexpError
      nil
    end

    # Whether each match goes through this group from its beginning.
    def passed?(source, start, opening)
      return false if opening.match?(/\A\(\?(?:!|<!|<=|>|~|\()/)

      depth = 0
      source[start..].scan(PART) do |part|
        depth += 1 if part.start_with?("(")
        depth -= 1 if part == ")"
        return false if part == "|" && depth == 1
        return !Regexp.last_match.post_match.match?(/\A[?*{]/) if depth.zero?
      end
      false
    end

    def alternatives?(source)
      depth = 0
      source.scan(PART) do |part|
        depth += 1 if part.start_with?("(")
        depth -= 1 if part == ")"
        return true if part == "|" && depth.zero?
      end
      false
    end

    def narrow_state(state, byte)
      # A state without a Symbol name was made while lexing, so it is not kept.
      return state if byte > 127 || !state.name.is_a?(Symbol)

      (@states[state] ||= [])[byte] = Rouge::RegexLexer::State.new(state.name, rules(state, byte))
    end

    def rules(state, byte)
      state.rules.filter_map do |rule|
        if rule.is_a?(Rouge::RegexLexer::State)
          mixin = narrow(rule, byte)
          mixin unless mixin.rules.empty?
        else
          quick(rule) if first_characters(rule.re).include?(byte)
        end
      end
    end

    # JavaScript looks for the last closing parenthesis of the file after each name.
    # Whether there is one is all that counts, so the first will do.
    def quick(rule)
      @quick[rule] ||= if rule.re.source.end_with?(LAST_PARENTHESIS)
        source = rule.re.source.delete_suffix(LAST_PARENTHESIS) << '(?=(\(.*?\)))'
        Rouge::RegexLexer::Rule.new(Regexp.new(source, rule.re.options), rule.callback)
      else
        rule
      end
    end

    def first_characters(regexp)
      @characters[regexp] ||= begin
        atom = first_atom(regexp)
        options = regexp.options & (Regexp::IGNORECASE | Regexp::MULTILINE)
        atom ? ASCII.scan(Regexp.new(atom, options)).map(&:ord) : 0..127
      end
    end

    def first_atom(regexp)
      source = regexp.source
      return if regexp.options.anybits?(Regexp::EXTENDED) || !source.ascii_only? || source.match?(UNSUPPORTED)

      outline = source.gsub(/\\./m, "").gsub(/\[[^\]]*\]/, "")
      nil while outline.gsub!(/\([^()]*\)/, "")
      return if outline.include?("|")

      (source[LEADING_GROUP, 1] || source)[FIRST, 1]
    end
  end
  private_constant :RuleFilter
end
