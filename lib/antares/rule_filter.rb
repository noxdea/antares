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
    private_constant :ASCII, :ATOM, :FIRST, :LEADING_GROUP, :UNSUPPORTED

    def initialize
      @states = {}.compare_by_identity
      @characters = {}.compare_by_identity
    end

    # The state itself, or one of the same name with fewer rules.
    def narrow(state, byte)
      @states[state]&.[](byte) || narrow_state(state, byte)
    end

    private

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
          rule if first_characters(rule.re).include?(byte)
        end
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
