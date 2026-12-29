# frozen_string_literal: true

require_relative "test_helper"
require "antares/zaniah_highlighter"
require "zaniah/ui"

class ZaniahHighlighterTest < Minitest::Test
  Buffer = Struct.new(:rows) do
    def line_count = rows.length
    def line(index) = rows.fetch(index)
  end

  def test_maps_rouge_tokens_to_syntax_scopes_with_byte_ranges
    buffer = Buffer.new(["def greet", "  42"])
    adapter = Antares::ZaniahHighlighter.new(lexer: Rouge::Lexers::Ruby.new, buffer: buffer)

    assert_includes adapter.tokens(0, buffer.line(0)), [0...3, :keyword]
    assert_includes adapter.tokens(0, buffer.line(0)), [4...9, :function]
    assert_includes adapter.tokens(1, buffer.line(1)), [2...4, :number]
  end

  def test_rechecks_changed_lines_after_an_edit
    buffer = Buffer.new([+"value = 1", "puts value"])
    adapter = Antares::ZaniahHighlighter.new(lexer: Rouge::Lexers::Ruby.new, buffer: buffer)
    adapter.tokens(1, buffer.line(1))

    buffer.rows[0].replace("value = 'two'")
    adapter.edited(8...9, "'two'")

    assert_includes adapter.tokens(0, buffer.line(0)), [8...13, :string]
  end

  class Words < Rouge::RegexLexer
    def self.tag = "words_test"
    KINDS = [Comment, Comment::Single, Keyword::Type, Name::Class, Name::Namespace, Name::Decorator, Name::Constant, Name::Variable, Name::Builtin,
      Name::Function, Operator, Punctuation, Literal::String::Double, Literal::Number::Hex, Name, Text, Error].freeze
    state(:root) { KINDS.each_with_index { |kind, index| rule(/#{(97 + index).chr}/, kind) } }
  end

  def test_every_kind_of_token_has_a_scope
    scopes = %i[comment comment keyword type type type constant variable function function operator punctuation string number text text text]
    line = Words::KINDS.each_index.map { |index| (97 + index).chr }.join
    buffer = Buffer.new([line])
    tokens = Antares::ZaniahHighlighter.new(lexer: Words.new, buffer: buffer).tokens(0, line)
    assert_equal scopes, line.length.times.map { |column| tokens.find { |range, _| range.cover?(column) }.last }
  end

  def test_ranges_count_bytes_and_stay_inside_the_line
    buffer = Buffer.new(["é = \"日本\"", "x"])
    adapter = Antares::ZaniahHighlighter.new(lexer: Rouge::Lexers::Ruby.new, buffer: buffer)
    ranges = adapter.tokens(0, buffer.line(0)).map(&:first)
    assert_equal [0, 13], [ranges.first.begin, ranges.last.end]
    ranges.each_cons(2) { |left, right| assert_equal left.end, right.begin }
    assert_equal [0...1], adapter.tokens(1, "x").map(&:first)
    assert_empty adapter.tokens(0, "")
    [nil, 1, :x].each { |text| assert_raises(TypeError) { adapter.tokens(0, text) } }
    [nil, [], Struct.new(:line_count).new(1), Struct.new(:line).new(1)].each do |wrong|
      assert_raises(ArgumentError) { Antares::ZaniahHighlighter.new(lexer: Rouge::Lexers::Ruby.new, buffer: wrong) }
    end
  end

  def test_any_edits_give_the_tokens_of_a_fresh_highlighter
    parts = ["=begin", "=end", "x = 1", "def a", "end", "", "y = \"a", "b\"", "<<A", "A"]
    random = Random.new(4)
    buffer = Buffer.new(Array.new(6) { parts.sample(random: random) })
    adapter = Antares::ZaniahHighlighter.new(lexer: Rouge::Lexers::Ruby.new, buffer: buffer)
    60.times do |step|
      from = random.rand(buffer.rows.length + 1)
      buffer.rows[from, random.rand(3)] = Array.new(random.rand(3)) { parts.sample(random: random) }
      assert_same adapter, adapter.edited(0...0, "")
      fresh = Antares::ZaniahHighlighter.new(lexer: Rouge::Lexers::Ruby.new, buffer: buffer)
      buffer.rows.each_with_index { |text, index| assert_equal fresh.tokens(index, text), adapter.tokens(index, text), "step #{step}: #{buffer.rows.inspect}" }
    end
  end

  def test_code_editor_accepts_and_updates_highlighter
    buffer = Zaniah::UI::CodeEditor::TextBufferAdapter.new(Zaniah::TextBuffer.new("def greet"))
    adapter = Antares::ZaniahHighlighter.new(lexer: Rouge::Lexers::Ruby.new, buffer: buffer)
    editor = Zaniah::UI::CodeEditor.new(buffer: buffer, highlighter: adapter)

    assert_same adapter, editor.highlighter
    editor.replace(0...3, "class")
    assert_equal "class greet", editor.value
    assert_includes adapter.tokens(0, editor.buffer.line(0)), [0...5, :keyword]
  end
end
