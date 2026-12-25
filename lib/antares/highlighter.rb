# frozen_string_literal: true

require "timeout"

module Antares
  class Highlighter
    STRATEGIES = %i[auto incremental window full].freeze
    # Window mode lexes past the requested line and caches the lines that still
    # saw WINDOW_LOOKAHEAD following ones, so line-by-line readers share a scan.
    WINDOW_AHEAD = 96
    WINDOW_LOOKAHEAD = 32
    private_constant :WINDOW_AHEAD, :WINDOW_LOOKAHEAD
    attr_reader :strategy, :requested_strategy, :frontier, :checkpoints, :last_scanned_lines, :fallback_reason

    def initialize(lexer:, lines:, line_count:, strategy: :auto, checkpoint_interval: 64,
      window_context: 200, max_bytes: 8 * 1024 * 1024, max_lines: 100_000,
      max_line_bytes: 16_384, max_checkpoint_bytes: 256 * 1024, max_seconds: 0.25)
      raise ArgumentError, "unknown strategy #{strategy.inspect}" unless STRATEGIES.include?(strategy)
      raise ArgumentError, "lines and line_count must be callable" unless lines.respond_to?(:call) && line_count.respond_to?(:call)
      {checkpoint_interval: checkpoint_interval, max_bytes: max_bytes, max_lines: max_lines,
        max_line_bytes: max_line_bytes, max_checkpoint_bytes: max_checkpoint_bytes}.each do |name, value|
        raise ArgumentError, "#{name} must be a positive integer" unless value.is_a?(Integer) && value.positive?
      end
      raise ArgumentError, "window_context must be nonnegative" unless window_context.is_a?(Integer) && window_context >= 0
      raise ArgumentError, "max_seconds must be positive" unless max_seconds.is_a?(Numeric) && max_seconds.positive?
      @template = lexer
      @lines, @line_count = lines, line_count
      @requested_strategy = strategy
      @strategy = strategy == :auto ? Antares.compatible?(lexer) : strategy
      @checkpoint_interval, @window_context = checkpoint_interval, window_context
      @max_bytes, @max_lines, @max_line_bytes = max_bytes, max_lines, max_line_bytes
      @max_checkpoint_bytes, @max_seconds = max_checkpoint_bytes, max_seconds
      @tokens, @fingerprints, @checkpoints = {}, [], {}
      @frontier = @last_scanned_lines = 0
      @count = count
      @dirty_until = 0
      @filter = RuleFilter.new
      initialize_lexer
    rescue UnsupportedLexerError => error
      raise unless strategy == :auto || strategy == :window || strategy == :full
      @template = lexer
      @strategy = :window if strategy == :auto
      @fallback_reason = error.message
    end

    def tokens_for(index)
      validate_index(index)
      advance(until_line: index) unless @tokens[index] && index < frontier && !@recheck
      @tokens[index] || plain(index)
    end

    def tokens_in(range)
      indexes = range.to_a
      return [] if indexes.empty?
      indexes.each { |index| validate_index(index) }
      advance(until_line: indexes.max, from_line: indexes.min)
      indexes.map { |index| @tokens[index] || plain(index) }
    end

    def structure
      @structure ||= Structure.build(
        language: @template.class.tag,
        lines: @lines,
        line_count: @line_count,
        tokens_for: method(:tokens_for),
        tokens_in: method(:tokens_in),
        stabilize: method(:stabilize_structure)
      )
    end

    # Provider contents must already reflect this line edit. Indices are zero based.
    def edit(from_line:, removed:, inserted:)
      values = [from_line, removed, inserted]
      raise ArgumentError, "edit fields must be nonnegative integers" unless values.all? { |value| value.is_a?(Integer) && value >= 0 }
      raise RangeError, "edit outside previous document" unless from_line <= @count && from_line + removed <= @count
      updated_count = count
      raise ArgumentError, "line_count disagrees with edit" unless updated_count == @count - removed + inserted
      separator_line = if from_line.positive? &&
        ((from_line == @count && inserted.positive?) || (from_line + removed == @count && inserted.zero? && removed.positive?))
        from_line - 1
      end
      # The rule ending the previous line may have matched greedily or looked
      # ahead into the edited line, so that line is always lexed again.
      restart_from = [(separator_line || from_line) - 1, 0].max
      source_edit = @source_edit ? nil : (@source && [@source, @offsets, @count, from_line, removed, inserted])
      @last_scanned_lines = 0
      if strategy == :incremental
        @tokens.slice!(frontier..) if @old_fingerprints
        start = @checkpoints.keys.select { |line| line <= restart_from && line <= frontier }.max || 0
        checkpoint = @checkpoints.fetch(start)
        @tokens[from_line, removed] = Array.new(inserted)
        @fingerprints[from_line, removed] = Array.new(inserted)
        @probes[from_line, removed] = Array.new(inserted)
        shift_checkpoints(from_line, removed, inserted)
        @old_fingerprints = @fingerprints
        @old_checkpoints = @checkpoints.dup
        restart(start, checkpoint)
        @dirty_until = from_line + inserted
        @recheck = true
      else
        @tokens.clear
        @frontier = 0
      end
      @count = updated_count
      @source_edit = source_edit
      @source = @offsets = @driver = nil
      @structure&.edit(from_line: from_line, removed: removed, inserted: inserted)
      @structure&.edit(from_line: separator_line, removed: 1, inserted: 1) if separator_line
      self
    end

    # frontier is the first line not yet proven current (an exclusive boundary).
    def advance(until_line:, from_line: nil)
      return self if @count.zero?
      validate_index(until_line)
      @last_scanned_lines = 0
      return self if until_line < frontier && @tokens[until_line] && !@recheck &&
        (from_line.nil? || (from_line..until_line).all? { |line| @tokens[line] })
      fallback!(:window, "document exceeds #{@max_lines} lines") if @count > @max_lines && strategy != :window
      # advance_window sets its own deadline. Two nested deadlines that expire
      # together can interrupt the caller after this method has returned.
      if strategy == :window
        advance_window(from_line || until_line, until_line)
      else
        Timeout.timeout(@max_seconds) { strategy == :full ? advance_full : advance_incremental(until_line) }
      end
      self
    rescue ResourceLimitError, UnsupportedLexerError => error
      raise if requested_strategy == :incremental && error.is_a?(UnsupportedLexerError)
      fallback!(:window, error.message)
      advance_window(from_line || until_line, until_line)
      self
    rescue Timeout::Error
      long = strategy == :incremental
      fallback!(:window, "lexing exceeded #{@max_seconds} seconds")
      # The way to a line far down a long document can take too long when the lines around it do not.
      return advance_window(from_line || until_line, until_line).then { self } if long

      ((from_line || until_line)..until_line).each { |index| @tokens[index] = plain(index) }
      @frontier = until_line + 1
      self
    end

    def checkpoint_bytes = checkpoints.values.sum(&:bytesize)

    private

    def initialize_lexer
      @lexer = fresh_lexer
      if strategy == :incremental
        raise UnsupportedLexerError, "#{@lexer.class.tag} has a custom stream driver" unless LexerDriver.supported?(@lexer)
        @checkpoints[0] = LexerStateSnapshot.new(@lexer, max_bytes: @max_checkpoint_bytes)
        @tokens = []
        @probes = []
        @prefix = []
        @memo = {}
      end
    end

    def restart(line, checkpoint)
      @fingerprints = @old_fingerprints[0..line]
      @checkpoints.delete_if { |position, _| position > line }
      @checkpoints[line] = checkpoint
      # A deletion at the restart line shifts the old suffix's state onto it.
      @fingerprints[line] = checkpoint.fingerprint
      @frontier = line
      @lexer = checkpoint.restore
      @prefix = checkpoint.prefix
    end

    # An edit can complete a match that began far above it, as the end of a block comment
    # does, or break one. Such attempts are repeated, and the first one with another
    # result is where lexing starts again.
    def recheck
      @recheck = false
      scanner = StringScanner.new(@source, fixed_anchor: true)
      changed = (0...frontier).find do |line|
        @probes[line]&.any? do |column, regexp, size|
          scanner.pos = @offsets[line] + column
          scanner.match?(regexp) != size
        end
      end
      return unless changed

      start = @checkpoints.keys.select { |line| line <= changed }.max
      restart(start, @checkpoints.fetch(start))
    end

    def fresh_lexer
      lexer = LexerStateSnapshot.copy(@template)
      lexer.reset!
      lexer
    rescue UnsupportedLexerError
      @template.class.new(@template.options).tap(&:reset!)
    end

    def count
      value = @line_count.call
      raise ArgumentError, "line_count must return a nonnegative integer" unless value.is_a?(Integer) && value >= 0
      value
    end

    def validate_index(index)
      raise RangeError, "line outside document" unless index.is_a?(Integer) && index >= 0 && index < @count
    end

    def source_line(index)
      value = @lines.call(index)
      raise TypeError, "line provider must return a String" unless value.is_a?(String)
      encoding = value.encoding
      unless value.valid_encoding? && (encoding == Encoding::UTF_8 || encoding == Encoding::US_ASCII)
        raise EncodingError, "line provider must return valid UTF-8"
      end
      newline = value.index("\n")
      raise ArgumentError, "line provider returned multiple logical lines" if newline && newline != value.length - 1
      # Providers may omit separators, but an empty final line remains empty.
      index < @count - 1 && newline.nil? ? value + "\n" : value
    end

    def build_source
      return if @source
      if @source_edit
        build_edited_source
        @source_edit = nil
        return
      end
      parts = Array.new(@count)
      offsets = Array.new(@count + 1, 0)
      bytes = 0
      index = 0
      while index < @count
        line = source_line(index)
        line_bytes = line.bytesize
        raise ResourceLimitError, "line exceeds #{@max_line_bytes} bytes" if line_bytes > @max_line_bytes
        bytes += line_bytes
        raise ResourceLimitError, "document exceeds #{@max_bytes} bytes" if bytes > @max_bytes
        parts[index] = line
        offsets[index + 1] = bytes
        index += 1
      end
      @source, @offsets = parts.join.freeze, offsets.freeze
    end

    def build_edited_source
      old_source, old_offsets, old_count, from_line, removed, inserted = @source_edit
      first = [from_line - 1, 0].max
      old_suffix = from_line + removed
      new_suffix = from_line + inserted
      prefix_bytes = old_offsets.fetch(first)
      suffix_bytes = old_offsets.fetch(old_suffix)
      offsets = old_offsets[0..first]
      middle = []
      bytes = prefix_bytes
      index = first
      while index < new_suffix
        line = source_line(index)
        line_bytes = line.bytesize
        raise ResourceLimitError, "line exceeds #{@max_line_bytes} bytes" if line_bytes > @max_line_bytes
        bytes += line_bytes
        middle << line
        offsets << bytes
        index += 1
      end
      total = bytes + old_source.bytesize - suffix_bytes
      raise ResourceLimitError, "document exceeds #{@max_bytes} bytes" if total > @max_bytes

      source = String.new(capacity: total, encoding: Encoding::UTF_8)
      source << old_source.byteslice(0, prefix_bytes) << middle.join << old_source.byteslice(suffix_bytes..)
      delta = bytes - suffix_bytes
      suffix_offsets = old_offsets[old_suffix + 1..old_count]
      offsets.concat(delta.zero? ? suffix_offsets : suffix_offsets.map { |offset| offset + delta })
      @source, @offsets = source.freeze, offsets.freeze
    end

    def advance_incremental(until_line)
      build_source
      recheck if @recheck
      return if until_line < frontier && @tokens[until_line]

      @driver ||= LexerDriver.new(@lexer, @source, @offsets, start_line: frontier, prefix: @prefix, filter: @filter, probes: true) do |line, tokens, probes|
        @tokens[line] = tokens
        @probes[line] = probes
      end
      before = @driver.scanned_lines
      checkpoint = @checkpoints.keys.select { |line| line <= frontier }.max
      @driver.advance(until_line: until_line) do |line, lexer, prefix|
        fingerprint = LexerStateSnapshot.recall(lexer, prefix, @memo)
        previous = @old_fingerprints&.[](line)
        @fingerprints[line] = fingerprint
        @frontier = line
        if line >= @dirty_until && previous == fingerprint && @tokens[line]
          # Only the declared edited interval changed. Equal state at an aligned
          # old boundary makes the untouched cached suffix reusable.
          @frontier += 1 while @tokens[@frontier]
          @fingerprints[line..] = @old_fingerprints[line..frontier]
          @checkpoints.merge!(@old_checkpoints.select { |position, _| position >= line && position <= frontier })
          @old_fingerprints = @old_checkpoints = nil
          frontier > until_line
        else
          if line - checkpoint >= @checkpoint_interval || line == @count || @checkpoints.key?(line)
            @checkpoints[line] = LexerStateSnapshot.new(lexer, max_bytes: @max_checkpoint_bytes, prefix: prefix)
            checkpoint = line
          end
          false
        end
      end
      @last_scanned_lines = @driver.scanned_lines - before
      @frontier = [@frontier, @driver.line].max
      @old_fingerprints = @old_checkpoints = nil if frontier >= @count
    end

    def advance_full
      build_source
      @tokens = split_tokens(fresh_lexer.lex(@source), 0)
      @frontier = @count
      @last_scanned_lines = @count
    end

    def advance_window(first, last)
      Timeout.timeout(@max_seconds) { window_tokens(first, last) }
    rescue Timeout::Error, ResourceLimitError => error
      @fallback_reason = error.is_a?(Timeout::Error) ?
        "window lexing exceeded #{@max_seconds} seconds" : error.message
      (first..last).each { |index| @tokens[index] ||= plain(index) }
      @frontier = [@frontier, last + 1].max
    end

    def window_tokens(first, last)
      finish = [last + WINDOW_AHEAD, @count - 1].min
      source = +""
      offsets = [0]
      selected = []
      ([first - @window_context, 0].max..finish).each do |index|
        line = source_line(index)
        if line.bytesize > @max_line_bytes || source.bytesize + line.bytesize > @max_bytes
          break finish = index - 1 if index > last

          @tokens[index] ||= plain(index) if index >= first
        else
          selected << index
          source << line
          offsets << source.bytesize
        end
      end
      cached = [last, finish == @count - 1 ? finish : finish - WINDOW_LOOKAHEAD].max
      rows = window_rows(source, offsets)
      # Context lines are not cached: they were lexed with less context than promised.
      selected.each_with_index do |index, offset|
        @tokens[index] ||= rows.fetch(offset, [].freeze) if index.between?(first, cached)
      end
      @frontier = [@frontier, cached + 1].max
      @last_scanned_lines = selected.length
    end

    def window_rows(source, offsets)
      lexer = fresh_lexer
      return split_tokens(lexer.lex(source), 0) unless LexerDriver.supported?(lexer)

      rows = {}
      LexerDriver.new(lexer, source, offsets, filter: @filter) { |line, tokens| rows[line] = tokens }
        .advance(until_line: offsets.length)
      rows
    end

    def split_tokens(tokens, first)
      result = {first => []}
      line = first
      tokens.each do |type, value|
        next if value.empty?
        unless value.include?("\n")
          row = result[line] ||= []
          row.last&.first == type ? row.last[1] << value : row << [type, value.dup]
          next
        end
        value.each_line do |part|
          row = result[line] ||= []
          row.last&.first == type ? row.last[1] << part : row << [type, part.dup]
          line += 1 if part.end_with?("\n")
        end
      end
      result.transform_values { |row| row.each { |pair| pair.last.freeze; pair.freeze }.freeze }
    end

    def plain(index)
      value = source_line(index)
      value.empty? ? [].freeze : [[Rouge::Token::Tokens::Text, value.dup.freeze].freeze].freeze
    end

    def fallback!(strategy, reason)
      @strategy, @fallback_reason = strategy, reason
      @source_edit = nil
      @driver = @source = @offsets = nil
      @tokens = {}
      @checkpoints.clear
      @fingerprints.clear
      @old_fingerprints = @old_checkpoints = nil
      @recheck = false
      @frontier = 0
    end

    def shift_checkpoints(first, removed, inserted)
      delta = inserted - removed
      @checkpoints = @checkpoints.each_with_object({}) do |(line, value), shifted|
        if line < first
          shifted[line] = value
        elsif line >= first + removed
          shifted[line + delta] = value
        end
      end
    end

    def stabilize_structure(from_line)
      return 0 if @count.zero?
      advance(until_line: @count - 1, from_line: from_line)
      strategy == :incremental && @driver ? [@driver.line, @count].min : @count
    end
  end
end
