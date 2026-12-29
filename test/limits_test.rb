# frozen_string_literal: true

require "test_helper"

class LimitsTest < Minitest::Test
  class Stateful < Rouge::RegexLexer
    def self.tag = "stateful_test"
    Pair = Struct.new(:left, :right)
    Counter = Class.new { attr_accessor :value }
    class << self
      attr_accessor :extra
    end
    start { @extra = self.class.extra.call }
    state(:root) { rule(/\w+/, Name); rule(/\s+/, Text); rule(/./, Punctuation) }
  end

  def highlighter(lines, lexer: Rouge::Lexers::Ruby.new, **options)
    Antares::Highlighter.new(lexer: lexer, lines: ->(index) { lines[index] }, line_count: -> { lines.length }, max_seconds: 5, **options)
  end

  def texts(rows) = rows.map { |row| row.map(&:last).join }
  def types(row) = row.map { |type, _| type.qualname }

  def test_options_are_checked
    [{strategy: :other}, {checkpoint_interval: 0}, {max_bytes: 0}, {max_lines: 1.5}, {max_line_bytes: -1}, {max_checkpoint_bytes: nil},
      {window_context: -1}, {window_context: 1.0}, {max_seconds: 0}, {max_seconds: "1"}].each do |options|
      assert_raises(ArgumentError, options.inspect) { highlighter(["x"], **options) }
    end
    assert_raises(ArgumentError) { Antares::Highlighter.new(lexer: Rouge::Lexers::Ruby.new, lines: [], line_count: -> { 0 }) }
    assert_raises(ArgumentError) { Antares::Highlighter.new(lexer: Rouge::Lexers::Ruby.new, lines: ->(_) { "" }, line_count: 0) }
    [-1, nil, 1.0].each do |count|
      assert_raises(ArgumentError) { Antares::Highlighter.new(lexer: Rouge::Lexers::Ruby.new, lines: ->(_) { "" }, line_count: -> { count }) }
    end
    assert highlighter(["x"], checkpoint_interval: 1, window_context: 0, max_lines: 1, max_line_bytes: 1, max_bytes: 1)
  end

  def test_edits_are_checked
    lines = ["a\n", "b\n"]
    driver = highlighter(lines)
    [[-1, 0, 0], [0, -1, 0], [0, 0, -1], [0.0, 0, 0], [0, nil, 0]].each do |from, removed, inserted|
      assert_raises(ArgumentError) { driver.edit(from_line: from, removed: removed, inserted: inserted) }
    end
    [[3, 0, 0], [1, 2, 2], [2, 1, 1]].each do |from, removed, inserted|
      assert_raises(RangeError) { driver.edit(from_line: from, removed: removed, inserted: inserted) }
    end
    lines << "c\n"
    assert_same driver, driver.edit(from_line: 2, removed: 0, inserted: 1)
    assert_equal lines, texts(driver.tokens_in(0...3))
  end

  def test_ranges_and_empty_documents
    lines = ["a\n", "b\n"]
    driver = highlighter(lines)
    assert_empty driver.tokens_in(1...1)
    [2, -1, 0.0, nil].each { |line| assert_raises(RangeError, line.inspect) { driver.tokens_for(line) } }
    assert_raises(RangeError) { driver.tokens_in(1..2) }
    assert_equal ["b\n"], texts(driver.tokens_in(1..1))

    empty = highlighter([])
    assert_empty empty.tokens_in(0...0)
    assert_same empty, empty.advance(until_line: 0)
    assert_empty empty.structure.brackets
    assert_empty empty.structure.fold_regions
  end

  def test_line_providers_must_return_text
    assert_raises(TypeError) { highlighter([nil]).tokens_for(0) }
    assert_raises(EncodingError) { highlighter(["é".encode(Encoding::ISO_8859_1)]).tokens_for(0) }
    assert_raises(EncodingError) { highlighter(["a\xFF"]).tokens_for(0) }
    assert_raises(ArgumentError) { highlighter(["a\nb"]).tokens_for(0) }
  end

  def test_limits_count_whole_documents_also_after_an_edit
    {max_lines: [["x\n"] * 3, ["x\n"] * 4], max_line_bytes: [["é\n"], ["éa\n"]], max_bytes: [["ab\n", "é\n"], ["ab\n", "éa\n"]]}.each do |option, (good, bad)|
      limit = {max_lines: 3, max_line_bytes: 3, max_bytes: 6}.fetch(option)
      within = highlighter(good, strategy: :incremental, option => limit)
      assert_equal good, texts(within.tokens_in(0...good.length))
      assert_equal :incremental, within.strategy, option
      beyond = highlighter(bad, strategy: :incremental, option => limit)
      assert_equal bad, texts(beyond.tokens_in(0...bad.length))
      assert_equal :window, beyond.strategy, option
      assert_match(/exceeds #{limit}/, beyond.fallback_reason)

      lines = good.dup
      edited = highlighter(lines, strategy: :incremental, option => limit)
      edited.tokens_in(0...lines.length)
      from = good.length - 1
      lines[from..] = bad[from..]
      edited.edit(from_line: from, removed: 1, inserted: bad.length - from)
      assert_equal bad, texts(edited.tokens_in(0...lines.length))
      assert_equal :window, edited.strategy, option
      assert_match(/exceeds #{limit}/, edited.fallback_reason)
    end
  end

  def test_only_the_line_that_is_too_long_loses_its_types
    lines = ["def a\n", "x = '#{"y" * 40}'\n", "end\n"]
    driver = highlighter(lines, strategy: :window, max_line_bytes: 20)
    assert_equal lines, texts(driver.tokens_in(0..2))
    assert_equal ["Keyword", ["Text"], "Keyword"], [types(driver.tokens_for(0)).first, types(driver.tokens_for(1)), types(driver.tokens_for(2)).first]
    # One such line below what was asked for makes no difference.
    assert_equal "Keyword", types(highlighter(lines, strategy: :window, max_line_bytes: 20).tokens_for(0)).first
  end

  def test_a_lexer_with_its_own_stream_cannot_be_incremental
    lexer = Class.new(Rouge::Lexer) do
      def self.tag = "own_stream_test"
      def stream_tokens(string) = yield(Rouge::Token::Tokens::Keyword, string)
    end
    driver = highlighter(["a\n", "b\n"], lexer: lexer.new)
    assert_equal :window, driver.strategy
    assert_equal [["Keyword"], ["Keyword"]], driver.tokens_in(0..1).map { |row| types(row) }
    assert_equal [["Keyword"]], highlighter(["a\n"], lexer: lexer.new, strategy: :full).tokens_in(0..0).map { |row| types(row) }
    error = assert_raises(Antares::UnsupportedLexerError) { highlighter(["a\n"], lexer: lexer.new, strategy: :incremental) }
    assert_match(/custom stream/, error.message)
  end

  def test_lexer_state_of_many_kinds_survives_a_checkpoint
    counter = Stateful::Counter.new.tap { |value| value.value = [1, "a"] }
    [Set["a", ["b"]], Stateful::Pair.new("a", {"k" => ["v"]}), counter, /a/i, Encoding::UTF_8, Hash.new("d").merge("a" => "b"), String, 1.5].each do |value|
      Stateful.extra = -> { value }
      lexer = Stateful.new.tap(&:reset!)
      snapshot = Antares::LexerStateSnapshot.new(lexer)
      restored = snapshot.restore.instance_variable_get(:@extra)
      assert_equal value.class, restored.class
      value.equal?(counter) ? assert_equal(value.value, restored.value) : assert(value == restored, value.inspect)
      assert_equal "d", restored["other"] if value.is_a?(Hash)
      assert_equal snapshot.fingerprint, Antares::LexerStateSnapshot.new(snapshot.restore).fingerprint
      assert_equal ["a", "\n"], highlighter(["a\n"], lexer: Stateful.new, strategy: :incremental).tokens_for(0).map(&:last)
    end
  end

  def test_different_lexer_states_have_different_fingerprints
    shared = "s"
    states = [nil, true, 1, "a", :a, ["a"], ["a", "a"], [["a"]], {"a" => 1}, {"a" => 2}, Hash.new(1), Set["a"], Set["b"], /a/, /a/i, /b/, String, Array,
      Encoding::UTF_8, Encoding::BINARY, "a".b, Stateful::Pair.new(1, 2), Stateful::Pair.new(1, 3), [[shared], [shared]], (list = ["s"]; [list, list])]
    prints = states.map { |state| Antares::LexerStateSnapshot.fingerprint(state) }
    assert_equal states.length, prints.uniq.length
    assert_equal prints[5], Antares::LexerStateSnapshot.fingerprint(["a"])
    refute_equal Antares::LexerStateSnapshot.fingerprint("a", [["Text", "x"]]), Antares::LexerStateSnapshot.fingerprint("a", [["Text", "y"]])
  end

  def test_lexer_state_that_cannot_be_copied_is_refused
    many = Array.new(10_001) { [] }
    [proc {}, Hash.new { 1 }, $stdout, StringScanner.new("a"), "a".match(/a/), "a".method(:to_s), Object.new, many].each do |value|
      Stateful.extra = -> { value }
      lexer = Stateful.new.tap(&:reset!)
      assert_raises(Antares::UnsupportedLexerError, value.class.name) { Antares::LexerStateSnapshot.new(lexer) }
    end
    Stateful.extra = -> { "x" * 2_000 }
    lexer = Stateful.new.tap(&:reset!)
    size = Antares::LexerStateSnapshot.new(lexer).bytesize
    assert_operator size, :>, 2_000
    assert_equal size, Antares::LexerStateSnapshot.new(lexer, max_bytes: size).bytesize
    assert_raises(Antares::ResourceLimitError) { Antares::LexerStateSnapshot.new(lexer, max_bytes: size - 1) }
  end
end
