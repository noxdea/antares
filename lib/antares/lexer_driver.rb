# frozen_string_literal: true

require "strscan"

module Antares
  # Reuses Rouge's own rule interpreter. Supplying the complete bounded source
  # preserves cross-line matches, fixed anchors and lookbehind at checkpoints.
  class LexerDriver
    attr_reader :lexer, :line, :scanner, :scanned_lines

    def self.supported?(lexer)
      lexer.is_a?(Rouge::RegexLexer) && lexer.method(:stream_tokens).owner == Rouge::RegexLexer
    end

    # With probes: true, the block also gets the attempts that began in the line and could read far below it:
    # [column, expression, matched bytes or nil].
    # The prefix holds the tokens of the start line that come before the place to start from.
    def initialize(lexer, source, offsets, start_line: 0, prefix: [], filter: RuleFilter.new, probes: false, &emit)
      raise UnsupportedLexerError, "#{lexer.class.tag} has a custom stream driver" unless self.class.supported?(lexer)
      @lexer = lexer
      @source = source
      @offsets = offsets
      @filter = filter
      @line = start_line
      @scanned_lines = 0
      @emit = emit
      @tokens = prefix.map { |type, text| [type, text.dup] }
      @entered = start_line
      @record = probes
      @probes = nil
      @scanner = StringScanner.new(source, fixed_anchor: true)
      @scanner.pos = offsets.fetch(start_line) + prefix.sum { |_, text| text.bytesize }
      lexer.instance_variable_set(:@current_stream, scanner)
      lexer.instance_variable_set(:@output_stream, method(:token).to_proc)
      lexer.instance_variable_set(:@states, lexer.class.states)
      lexer.instance_variable_set(:@null_steps, 0)
    end

    # Checkpoint only after an entire Rouge rule callback, never inside a yield:
    # callbacks frequently emit a token before updating their persistent state.
    # One rule often takes a line break and the indentation after it, so the first
    # place in a line can be past its beginning. The block gets the tokens before it.
    def advance(until_line:)
      until scanner.eos? || line > until_line
        before = scanner.pos
        state = @filter.narrow(lexer.state, @source.getbyte(before))
        if @record && (far = @filter.far(state))
          column = before - @offsets[line]
          far.each do |regexp, near|
            (@probes ||= []) << [column, regexp, scanner.match?(regexp)].freeze if !near || scanner.match?(near)
          end
        end
        success = lexer.step(state, scanner)
        token(Rouge::Token::Tokens::Error, scanner.getch) unless success
        next if line == @entered

        @entered = line
        return if block_given? && !scanner.eos? && yield(line, lexer, @tokens)
      end
      if scanner.eos?
        finish_line unless @tokens.empty?
        finish_line while line < @offsets.length - 1
        yield(line, lexer, @tokens) if block_given?
      end
      self
    end

    private

    def token(type, value)
      return if value.nil? || value.empty?
      return append(type, value) unless value.include?("\n")

      value.each_line do |part|
        append(type, part)
        finish_line if part.end_with?("\n")
      end
    end

    def append(type, part)
      last = @tokens.last
      last && last[0] == type ? last[1] << part : @tokens << [type, part.dup]
    end

    def finish_line
      @emit.call(line, @tokens.map { |pair| pair[1].freeze; pair.freeze }.freeze, @probes)
      @tokens = []
      @probes = nil
      @line += 1
      @scanned_lines += 1
    end
  end
end
