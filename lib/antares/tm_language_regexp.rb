# frozen_string_literal: true

module Antares
  # Grammars are written for Oniguruma. This rewrites what Ruby's Onigmo reads
  # differently or rejects: Unicode classes, \x{...}, \N and \O, numbered access
  # to named groups, and look-behinds that can match text of several lengths.
  class TMLanguageRegexp
    MAX_BRANCHES = 2_000
    MAX_LENGTH = 128 * 1024
    MAX_CLASSES = 4_096
    # An unbounded repetition in a look-behind is tried up to this many times.
    REPETITIONS = [64, 24, 8, 3].freeze
    TOKEN = /
      \\x\{\h+\} | \\[kg](?:<[^>]*>|'[^']*') | \\[pP]\{[^}]*\} | \\u\{[^}]*\} | \\. |
      (?<class>\[\^?+\]?+(?>\\.|\[:\^?\w+:\]|\g<class>|[^\[\]\\]++)*+\]) |
      \(\?\#[^)]*\) | \(\?<[A-Za-z_][\w-]*> | \(\?<?[=!>:] | \(\?~ | \(\?[a-z-]+[:)] | \( |
      \{\d*,?\d*\}[?+]? | [*+?][?+]? | .
    /mx
    QUANTIFIER = /\A(?:[*+?]|\{(?:\d+,?\d*|,\d+)\})[?+]?\z/
    ZERO_WIDTH = /\A(?:\\[AbBGzZ]|[\^$])\z/

    REWRITTEN = /\\(?:x\{|[NOz])|\(\?<[A-Za-z_]|\{\d+,\d+\}/
    NEVER = /(?!)/
    private_constant :REWRITTEN, :NEVER

    Alternatives = Struct.new(:branches, :captures, :open_ended)

    # The regular expression, and the look-behind that it had to give up: a
    # match counts if the text before it does (not) end with that expression.
    attr_reader :regexp, :behind, :negative

    # Published expressions often leave "]" unescaped, and Ruby warns each time.
    def self.compile(source)
      verbose, $VERBOSE = $VERBOSE, nil
      Regexp.new(source)
    ensure
      $VERBOSE = verbose
    end

    def initialize(source)
      @regexp = attempt("(?u)#{source}")
      return if @regexp && !source.match?(REWRITTEN)

      @tokens = tokenize(source)
      @regexp = attempt("(?u)#{rewrite.join}", /look-behind/)
      expand_look_behinds unless @regexp
    end

    private

    def compile(source) = self.class.compile(source)

    # nil if Ruby rejects the expression for a reason that rewriting can remove.
    def attempt(source, reasons = /look-behind|escape|backref|group name|repeat range|too big/)
      compile(source)
    rescue RegexpError => error
      raise unless error.message.match?(reasons)
    end

    def tokenize(source)
      # Reading classes inside classes takes time that grows with the square of the depth.
      raise RegexpError, "too many character classes" if source.count("[") > MAX_CLASSES

      extended = source.match?(/\(\?[a-wyz]*x/)
      tokens = []
      position = 0
      while position < source.length
        token = extended && source[position] == "#" ? source.match(/[^\n]*/, position)[0] : source.match(TOKEN, position)[0]
        raise RegexpError, "premature end of char-class" if token == "["

        tokens << token unless extended && token.start_with?("#")
        position += token.length
      end
      tokens
    end

    def rewrite
      groups = {}
      count = 0
      @tokens.each do |token|
        count += 1 if token == "(" || token.match?(/\A\(\?<\w/)
        groups[token[3..-2]] = count if token.match?(/\A\(\?<\w/)
      end
      @tokens = @tokens.map { |token| rewrite_token(token, groups) }
    end

    def rewrite_token(token, groups)
      case token
      when /\A\[/ then token.gsub(/\\x\{(\h+)\}|\\N|\\./m) { |escape| $1 ? character($1) : escape }
      when /\A\\x\{(\h+)\}/ then character($1)
      when "\\N" then "[^\\n]"
      when "\\O" then "(?m:.)"
      # Lines end with a line break here, which TextMate does not count as the end.
      when "\\z" then "$(?!\\n)(?<!\\n)"
      when /\A\(\?<\w/ then "("
      when /\A\\([kg])[<']([\w-]+)[>']/ then groups.key?($2) ? "\\#{$1}<#{groups[$2]}>" : token
      when /\A\{(\d+),(\d+)\}/ then $1.to_i > $2.to_i ? "{#{$2},#{$1}}" : token
      else token
      end
    end

    def character(hexadecimal)
      code = [hexadecimal.hex, 0x10FFFF].min
      code.between?(0xD800, 0xDFFF) ? "\\uFFFD" : format("\\u{%X}", code)
    end

    def expand_look_behinds
      flags = @tokens.take_while { |token| token.match?(/\A\(\?[a-z-]+\)\z/) }
      lead = @tokens.take_while.with_index { |token, index| index < flags.length || token.match?(ZERO_WIDTH) }
      output = []
      @position = 0
      while @position < @tokens.length
        token = @tokens[@position]
        unless look_behind?(token)
          output << token
          @position += 1
          next
        end

        text, alternatives, body = look_behind
        if alternatives&.open_ended && output == lead && separable?(body, @position)
          @behind = compile("(?u)#{flags.join}(?:#{body.join})\\z")
          @negative = token == "(?<!"
          text = "()" * alternatives.captures
        end
        return @regexp = NEVER unless text

        output << text
      end
      # An expression that stays out of reach costs its own rule, not the grammar.
      source = output.join
      @regexp = accepted?(source) ? compile("(?u)#{source}") : NEVER
    end

    def look_behind?(token) = token == "(?<=" || token == "(?<!"

    # Reads the look-behind at the position: its text for Ruby (nil if there is
    # none), its alternatives if it was rewritten, and its tokens.
    def look_behind(limits = REPETITIONS)
      opening = @tokens[@position]
      first = @position
      alternatives = nil
      limits.each do |limit|
        @position = first + 1
        @limit = limit
        alternatives = alternatives_at_position
        break if alternatives.branches
      end
      body = @tokens[(first + 1)...(@position - 1)]
      original = @tokens[first...@position].join
      return [original, nil, body] if accepted?(original)

      text = "#{opening}#{alternatives.branches.join("|")})#{"()" * alternatives.captures}" if alternatives.branches
      [text, alternatives, body]
    end

    def accepted?(source)
      compile("(?u)#{source}")
      true
    rescue RegexpError => error
      !error.message.include?("look-behind")
    end

    # A leading look-behind can be checked by itself if the whole expression
    # depends on it and it does not look at what follows.
    def separable?(body, position)
      return false if body.any? { |token| token.match?(/\A(?:\\[AG]|\$|\(\?[=!])\z/) } || body.last.to_s.match?(/\A\\[bB]\z/)

      depth = 0
      @tokens[position..].none? do |token|
        depth += 1 if token.start_with?("(") && !token.end_with?(")")
        depth -= 1 if token == ")"
        depth.zero? && token == "|"
      end
    end

    # Reads up to the closing parenthesis. Branches are nil if there are too many.
    def alternatives_at_position
      all = Alternatives.new([], 0, false)
      current = [""]
      until @position >= @tokens.length || (token = @tokens[@position]) == ")"
        @position += 1
        if token == "|"
          all.branches = join(all.branches, current)
          current = [""]
          next
        end
        variants = quantified(variants_of(token, all), all)
        current = product(current, variants)
      end
      @position += 1
      all.branches = join(all.branches, current)&.uniq
      all
    end

    def join(left, right)
      left + right if left && right && left.length + right.length <= MAX_BRANCHES
    end

    def product(left, right)
      return unless left && right && left.length * right.length <= MAX_BRANCHES
      return if left.sum(&:length) * right.length + right.sum(&:length) * left.length > MAX_LENGTH

      left.flat_map { |first| right.map { |second| first + second } }
    end

    def variants_of(token, all)
      if look_behind?(token)
        @position -= 1
        text, = look_behind([@limit])
        return text && [text]
      end
      return [token] unless token.start_with?("(") && !token.end_with?(")")

      inner = alternatives_at_position
      all.captures += inner.captures + (token == "(" ? 1 : 0)
      all.open_ended ||= inner.open_ended
      return inner.branches if ["(", "(?:"].include?(token) || inner.branches.nil?

      token.match?(/\A\(\?[=!]/) ? ["#{token}#{inner.branches.join("|")})"] : inner.branches.map { |branch| "#{token}#{branch})" }
    end

    def quantified(variants, all)
      token = @tokens[@position]
      return variants unless token&.match?(QUANTIFIER)

      @position += 1
      least, most = bounds(token)
      all.open_ended ||= most.nil?
      return variants if variants&.length == 1 && variants[0].match?(ZERO_WIDTH)

      most ||= [least, @limit].max
      return variants && (least..most).map { |count| repeated(variants[0], count) } if variants.nil? || variants.length == 1

      power = [""]
      least.times { power = product(power, variants) }
      result = power
      (most - least).times do
        power = product(power, variants)
        result = join(result, power) if result
        break unless result && power
      end
      power && result
    end

    def bounds(token)
      case token[0]
      when "*" then [0, nil]
      when "+" then [1, nil]
      when "?" then [0, 1]
      else
        least, comma, most = token.match(/\{(\d*)(,?)(\d*)\}/).captures
        [least.to_i, comma.empty? ? least.to_i : (most.to_i unless most.empty?)]
      end
    end

    def repeated(text, count)
      return "" if count.zero?

      count == 1 ? text : "(?:#{text}){#{count}}"
    end
  end
end
