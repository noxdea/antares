# frozen_string_literal: true

module Antares
  # A scope selector such as "L:source.php - (string, comment)".
  class TMLanguageSelector
    TOKEN = /[LR]:|[\w.:][\w.:-]*|[,|()-]/
    NAME = /\A[\w.:]/
    PRIORITIES = {"L:" => -1, "R:" => 1}.freeze

    # Returns [priority, matcher] pairs; a matcher takes the open scopes.
    def self.parse(source) = new(source).parse

    def initialize(source)
      @tokens = source.scan(TOKEN)
    end

    def parse
      results = []
      until @tokens.empty?
        priority = PRIORITIES.key?(@tokens.first) ? PRIORITIES.fetch(@tokens.shift) : 0
        results << [priority, conjunction]
        break unless @tokens.shift == ","
      end
      results
    end

    private

    def conjunction
      matchers = []
      while (matcher = operand)
        matchers << matcher
      end
      ->(scopes) { matchers.all? { |matcher| matcher.call(scopes) } }
    end

    def operand
      case @tokens.first
      when "-"
        @tokens.shift
        excluded = operand
        ->(scopes) { excluded ? !excluded.call(scopes) : false }
      when "("
        @tokens.shift
        alternatives = [conjunction]
        while ["|", ","].include?(@tokens.first)
          @tokens.shift
          alternatives << conjunction
        end
        @tokens.shift if @tokens.first == ")"
        ->(scopes) { alternatives.any? { |matcher| matcher.call(scopes) } }
      when NAME
        names = []
        names << @tokens.shift while @tokens.first&.match?(NAME)
        ->(scopes) { nested?(names, scopes) }
      end
    end

    def nested?(names, scopes)
      from = 0
      names.all? do |name|
        index = (from...scopes.length).find { |position| scopes[position] == name || scopes[position].start_with?("#{name}.") }
        from = index + 1 if index
      end
    end
  end
end
