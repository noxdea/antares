# frozen_string_literal: true

require "test_helper"
require_relative "support/lexer_compatibility"

class HighlighterTest < Minitest::Test
  def highlighter(lines, lexer: Rouge::Lexers::Ruby.new, **options)
    Antares::Highlighter.new(lexer: lexer, lines: ->(index) { lines[index] }, line_count: -> { lines.length }, **options)
  end

  def names(rows) = rows.map { |row| row.map { |token, text| [token.qualname, text] } }

  def test_single_line_tokens_skip_empty_values_without_mutating_lexer_strings
    type = Rouge::Token::Tokens::Name
    source = "日本".freeze
    rows = highlighter([source]).send(:split_tokens, [[type, ""], [type, source], [type, "語\nlast"]], 0)
    assert_equal [["Name", "日本語\n"]], names([rows[0]]).first
    assert_equal [["Name", "last"]], names([rows[1]]).first
    assert_equal "日本", source
    assert rows[0].first.last.frozen?
  end

  def test_multiline_rules_are_identical_to_full_rouge_after_edits
    lines = ["=begin\n", "comment\n", "=end\n", "puts 42\n", ""]
    driver = highlighter(lines, strategy: :incremental, checkpoint_interval: 2)
    assert_equal LexerCompatibility.rows(Rouge::Lexers::Ruby.new, lines.join, lines.length), names(driver.tokens_in(0...lines.length))
    lines[1] = "another comment\n"
    driver.edit(from_line: 1, removed: 1, inserted: 1)
    assert_equal LexerCompatibility.rows(Rouge::Lexers::Ruby.new, lines.join, lines.length), names(driver.tokens_in(0...lines.length))
    assert_equal lines.length, driver.frontier
    assert_empty driver.tokens_for(4)
  end

  # Trying only the rules that can match the next character must not change a token.
  def test_window_tokens_match_rouge_for_every_lexer
    Rouge::Lexer.all.each do |klass|
      source = LexerCompatibility.samples(klass)[1].lines.first(60)
      expected = LexerCompatibility.rows(klass.new, source.join, source.length)
      assert_equal expected, names(highlighter(source, lexer: klass.new, strategy: :window, max_seconds: 60).tokens_in(0...source.length)), klass.tag
    end
  end

  def test_rules_with_unusual_beginnings_are_still_tried
    tokens = Rouge::Token::Tokens
    expressions = [/a?b/, /(a)?c/, /[a-c]*d/, /(?:e|f)g/, /h|i/, /J/i, / k # comment/x, /(?<=k)l/, /\[\]m/, /(n)(o)?/, /[^\W\d_a-z]/,
      /\d+?x/, /[&&[p]]|q/, /(r|s)t/, /(?i)u/, /v{0}w/, /v{2}/, /é/, /ß/i, /\u{79}/, /\x7a/, /\s/]
    lexer = Class.new(Rouge::RegexLexer) do
      state(:root) { expressions.each_with_index { |regexp, index| rule regexp, index.even? ? tokens::Name : tokens::Keyword } }
    end
    random = Random.new(1)
    source = Array.new(400) { Array.new(12) { "abcdefghiJjklmnopqrstuUvwxyzZ019_[] é日".chars.sample(random: random) }.join + "\n" }
    expected = LexerCompatibility.rows(lexer.new, source.join, source.length)
    assert_equal expected, names(highlighter(source, lexer: lexer.new, strategy: :window, window_context: 400, max_seconds: 60).tokens_in(0...source.length))
  end

  def test_incremental_convergence_reuses_untouched_suffix_and_sparse_checkpoints
    lines = Array.new(5000) { |index| "value_#{index} = #{index}\n" }
    driver = highlighter(lines, strategy: :incremental, max_seconds: 5)
    driver.advance(until_line: lines.length - 1)
    assert_operator driver.checkpoints.size, :<=, 81
    assert_operator driver.checkpoint_bytes, :<, 2_000_000
    untouched = driver.tokens_for(4999)
    lines[2497] = "value_2497 = 99\n"
    driver.edit(from_line: 2497, removed: 1, inserted: 1)
    driver.advance(until_line: 4999)
    assert_same untouched, driver.tokens_for(4999)
    assert_operator driver.last_scanned_lines, :<=, 3
    assert_equal LexerCompatibility.rows(Rouge::Lexers::Ruby.new, lines[2497], 1).first, names([driver.tokens_for(2497)]).first
  end

  def test_restoring_a_deleted_first_line_reclassifies_the_suffix
    lines = ["/*\n", "* note\n", "*/\n"]
    driver = highlighter(lines, lexer: Rouge::Lexers::Rust.new, strategy: :incremental)
    assert_equal [["Comment.Multiline", "* note\n"]], names([driver.tokens_for(1)]).first

    lines.shift
    driver.edit(from_line: 0, removed: 1, inserted: 0)
    assert_equal ["Operator", "*"], names([driver.tokens_for(0)]).first.first
    lines.unshift("/*\n")
    driver.edit(from_line: 0, removed: 0, inserted: 1)

    assert_equal [["Comment.Multiline", "* note\n"]], names([driver.tokens_for(1)]).first
  end

  def test_edit_after_a_checkpoint_reruns_a_rule_that_looks_into_the_edited_line
    lines = ["Subject: one\n", "body\n"]
    driver = highlighter(lines, lexer: Rouge::Lexers::Email.new, strategy: :incremental, checkpoint_interval: 1)
    driver.tokens_in(0..1)
    lines[1] = " continued\n"
    driver.edit(from_line: 1, removed: 1, inserted: 1)

    assert_equal LexerCompatibility.rows(Rouge::Lexers::Email.new, lines.join, 2), names(driver.tokens_in(0..1))
    assert_equal ["Name.Attribute", " one\n"], names([driver.tokens_for(0)]).first.last
  end

  # Many lexers take a line break and the indentation after it as one token.
  def test_an_edit_inside_indented_code_scans_few_lines
    lines = ["module A\n"] + Array.new(500) { |index| "  call(#{index}) # note\n" } + ["end\n"]
    driver = highlighter(lines, strategy: :incremental)
    driver.tokens_in(0...lines.length)
    lines[300] = "  call(:other) \n"
    driver.edit(from_line: 300, removed: 1, inserted: 1)

    assert_equal names(highlighter(lines, strategy: :full).tokens_in(0...lines.length)), names(driver.tokens_in(0...lines.length))
    assert_operator driver.last_scanned_lines, :<=, 66
    assert(driver.tokens_for(300).all? { |_, text| text.encoding == Encoding::UTF_8 })
  end

  def test_text_far_below_can_change_the_lines_above
    lines = ["int a; /* open\n"] + Array.new(300) { |index| "int b#{index}; // call(#{index})\n" }
    driver = highlighter(lines, lexer: Rouge::Lexers::C.new, strategy: :auto)
    check = lambda do |line|
      assert_equal names(highlighter(lines, lexer: Rouge::Lexers::C.new, strategy: :full).tokens_in(line..line)), names([driver.tokens_for(line)])
    end
    check.call(300)

    lines[250] = "end */ int c;\n"
    driver.edit(from_line: 250, removed: 1, inserted: 1)
    [100, 0, 249, 250, 300].each(&check)
    lines[250] = "end int c;\n"
    driver.edit(from_line: 250, removed: 1, inserted: 1)
    [300, 0, 100, 250].each(&check)
    lines[200] = "int c;\n"
    driver.edit(from_line: 200, removed: 1, inserted: 1)
    [0, 200, 300].each(&check)
    assert_equal :incremental, driver.strategy
    assert_operator driver.last_scanned_lines, :<, 100
  end

  def test_a_line_that_takes_too_long_to_reach_is_read_from_its_surroundings
    slow = Class.new(Rouge::RegexLexer) do
      state(:root) { rule(/slow\n/) { sleep 0.01; token Rouge::Token::Tokens::Comment }; rule(/.+\n?/, Rouge::Token::Tokens::Keyword) }
    end
    lines = Array.new(300) { |index| index < 100 ? "slow\n" : "fast\n" }
    driver = highlighter(lines, lexer: slow.new, strategy: :incremental, window_context: 20, max_seconds: 0.2)

    assert_equal [["Keyword", "fast\n"]], names(driver.tokens_in(250..250)).first
    assert_equal :window, driver.strategy
  end

  def test_insert_delete_at_checkpoints_and_partial_lazy_frontier
    lines = Array.new(24) { |index| "puts #{index}\n" }
    driver = highlighter(lines, strategy: :incremental, checkpoint_interval: 4)
    driver.tokens_for(7)
    assert_equal 8, driver.frontier
    lines[4, 8] = ["text = <<~TEXT\n", "hello\n", "TEXT\n"]
    driver.edit(from_line: 4, removed: 8, inserted: 3)
    assert_equal LexerCompatibility.rows(Rouge::Lexers::Ruby.new, lines.join, lines.length), names(driver.tokens_in(0...lines.length))
    lines[0, 4] = []
    driver.edit(from_line: 0, removed: 4, inserted: 0)
    assert_equal LexerCompatibility.rows(Rouge::Lexers::Ruby.new, lines.join, lines.length), names(driver.tokens_in(0...lines.length))
  end

  def test_edit_updates_synthesized_final_line_separator
    lines = ["one"]
    driver = highlighter(lines, strategy: :incremental)
    assert_equal "one", driver.tokens_for(0).map(&:last).join

    lines << "two"
    driver.edit(from_line: 1, removed: 0, inserted: 1)
    assert_equal ["one\n", "two"], driver.tokens_in(0..1).map { |row| row.map(&:last).join }

    lines.pop
    driver.edit(from_line: 1, removed: 1, inserted: 0)
    assert_equal "one", driver.tokens_for(0).map(&:last).join
  end

  def test_full_window_unknown_lexer_and_provider_without_newlines
    lines = ["first = 1", "second = 2", ""]
    full = highlighter(lines, strategy: :full)
    assert_equal "first = 1\n", full.tokens_for(0).map(&:last).join
    assert_equal 3, full.frontier
    window = highlighter(lines, strategy: :window, window_context: 0)
    assert_equal "second = 2\n", window.tokens_for(1).map(&:last).join
    assert_equal ["first = 1\n", "second = 2\n", ""], window.tokens_in(0..2).map { |row| row.map(&:last).join }
    assert_equal :window, Antares.compatible?(Class.new(Rouge::Lexers::Ruby))
  end

  def test_window_tokens_do_not_depend_on_the_order_lines_are_read
    lines = ["/*\n"] + Array.new(8, "inside\n") + ["*/\n"] + Array.new(200, "int x;\n")
    options = {lexer: Rouge::Lexers::C.new, strategy: :window, window_context: 5}
    backwards = highlighter(lines, **options)
    rows = (0...lines.length).to_a.reverse.map { |index| backwards.tokens_for(index) }.reverse

    assert_equal [["Comment.Multiline", "inside\n"]], names([rows[4]]).first
    assert_equal names(highlighter(lines, **options).tokens_in(0..4)), names(rows[0..4])
  end

  def test_window_reads_line_by_line_without_lexing_the_context_for_each_line
    lines = Array.new(1000) { |index| "value_#{index} = #{index}\n" }
    [{}, {max_lines: 10}].each do |limits|
      reads = 0
      driver = Antares::Highlighter.new(lexer: Rouge::Lexers::Ruby.new, strategy: :window, **limits,
        lines: ->(index) { reads += 1; lines[index] }, line_count: -> { lines.length })
      rows = (500...560).map { |index| driver.tokens_for(index).map(&:last).join }

      assert_equal lines[500...560], rows
      assert_operator reads, :<, 600
    end
  end

  def test_line_provider_validation_accepts_one_separator_only
    assert_equal "name", highlighter(["name".encode(Encoding::US_ASCII)]).tokens_for(0).map(&:last).join
    assert_equal "name\r\n", highlighter(["name\r\n"]).tokens_for(0).map(&:last).join
    assert_raises(ArgumentError) { highlighter(["one\ntwo\n"]).tokens_for(0) }
    assert_raises(EncodingError) { highlighter(["\xFF".b]).tokens_for(0) }
  end

  def test_size_limits_fallback_without_truncating_text
    lines = ["x" * 100, "puts 1\n"]
    driver = highlighter(lines, strategy: :auto, max_line_bytes: 32)
    assert_equal lines.first + "\n", driver.tokens_for(0).map(&:last).join
    assert_equal :window, driver.strategy
    assert_operator driver.checkpoint_bytes, :<=, 1024
    assert_raises(RangeError) { driver.tokens_for(-1) }
    assert_raises(ArgumentError) { driver.edit(from_line: 0, removed: 1, inserted: 0) }
  end

  def test_snapshot_copies_nested_mutable_heredoc_state
    lexer = Rouge::Lexers::Ruby.new
    lexer.reset!
    lexer.continue_lex("text = <<~TEXT\n").to_a
    snapshot = Antares::LexerStateSnapshot.new(lexer)
    restored = snapshot.restore
    restored.instance_variable_get(:@heredoc_queue).first.last.replace("CHANGED")
    assert_equal "TEXT", lexer.instance_variable_get(:@heredoc_queue).first.last
    assert_equal "TEXT", snapshot.restore.instance_variable_get(:@heredoc_queue).first.last
  end

  def test_repeated_partial_edits_match_the_full_lexer
    [Rouge::Lexers::Python, Rouge::Lexers::Javascript, Rouge::Lexers::HTML, Rouge::Lexers::Rust].each do |klass|
      lines = LexerCompatibility.samples(klass)[1].lines
      random = Random.new(901)
      driver = highlighter(lines, lexer: klass.new, strategy: :incremental, checkpoint_interval: 4)
      35.times do |iteration|
        index = random.rand(lines.length) unless lines.empty?
        if index && !lines.empty?
          expected = LexerCompatibility.rows(klass.new, lines.join, lines.length)
          assert_equal expected[index], names([driver.tokens_for(index)]).first, "#{klass.tag}, partial #{iteration}"
        end
        first, removed, inserted = LexerCompatibility.mutate(lines, random, iteration)
        driver.edit(from_line: first, removed: removed, inserted: inserted)
      end
      assert_equal LexerCompatibility.rows(klass.new, lines.join, lines.length), names(driver.tokens_in(0...lines.length)), klass.tag
    end
  end

  def test_timeout_and_byte_ceiling_return_complete_plain_text
    slow = Class.new(Rouge::RegexLexer) do
      state :root do
        rule(/.+/m) { |match| sleep 0.05; token Text, match[0] }
      end
    end
    lines = ["unchanged text\n"]
    driver = highlighter(lines, lexer: slow.new, strategy: :full, max_seconds: 0.005)
    assert_equal lines, driver.tokens_in(0..0).map { |row| row.map(&:last).join }
    assert_equal :window, driver.strategy
    assert_match(/exceeded/, driver.fallback_reason)
    bounded = highlighter(lines, strategy: :full, max_bytes: 4)
    assert_equal lines.first, bounded.tokens_for(0).map(&:last).join
    assert_equal :window, bounded.strategy
  end
end
