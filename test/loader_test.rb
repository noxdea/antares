# frozen_string_literal: true

require "tempfile"
require "test_helper"

class LoaderTest < Minitest::Test
  def load(source, **options)
    source = JSON.generate(source) unless source.is_a?(String)
    Tempfile.create("grammar") do |file|
      file.binmode
      file.write(source)
      file.flush
      Antares::Grammar.load_tmlanguage(file.path, **options)
    end
  end

  def grammar(rules, **fields) = {"scopeName" => "source.test", "patterns" => rules}.merge(fields.transform_keys(&:to_s))
  def tokens(lexer, text) = lexer.lex(text).map { |token, part| [token.qualname, part] }

  def plist(rule, root: "<plist version=\"1.0\">")
    "#{root}<dict><key>scopeName</key><string>source.test</string><key>patterns</key><array><dict>#{rule}</dict></array></dict></plist>"
  end

  def rule(**fields) = fields.map { |name, value| "<key>#{name}</key>#{value.start_with?("<") ? value : "<string>#{value}</string>"}" }.join

  def test_scope_names_become_token_types
    {
      "invalid" => "Error", "comment.line" => "Comment", "string.regexp" => "Literal.String.Regex", "regex.x" => "Literal.String.Regex",
      "constant.character.escape" => "Literal.String.Escape", "string" => "Literal.String", "constant.numeric.hex" => "Literal.Number",
      "constant.language" => "Keyword.Constant", "keyword.control" => "Keyword", "storage.type" => "Keyword.Type",
      "storage.modifier" => "Keyword.Declaration", "entity.name.function" => "Name.Function", "entity.name.class" => "Name.Class",
      "entity.name.type.x" => "Name.Class", "support.class" => "Name.Class", "entity.other.attribute-name" => "Name.Attribute",
      "support.function" => "Name.Builtin", "variable" => "Name.Variable", "punctuation.x" => "Punctuation",
      "markup.heading.1" => "Generic.Heading", "markup.bold" => "Generic.Strong", "markup.italic" => "Generic.Emph",
      "constant.other" => "Name.Constant", "support.constant" => "Name.Constant", "entity.name.tag" => "Name",
      "source.embedded" => "Text", "text.html" => "Text", "meta.embedded.block" => "Text",
      # The innermost name with a type wins, and other names or parts of a name count for nothing.
      "Comment.Line" => "Comment", "string keyword" => "Keyword", "string meta.x" => "Literal.String",
      "commentary" => "Text", "meta.block" => "Text", "entity.names" => "Text", "keywords" => "Text"
    }.each do |scope, type|
      assert_equal [[type, "x"]], tokens(load(grammar([{"match" => "x", "name" => scope}])), "x"), scope
    end
  end

  def test_files_that_are_no_grammars_are_refused
    [nil, 1, "a\0b"].each { |path| assert_raises(ArgumentError) { Antares::Grammar.load_tmlanguage(path) } }
    [__dir__, File.join(__dir__, "missing.json")].each do |path|
      assert_raises(Antares::GrammarError) { Antares::Grammar.load_tmlanguage(path) }
    end
    ["", "  ", "text", "[]", "{", "{\"scopeName\":\"a\",\"x\":{\"b\":1,\"b\":2}}", "<plist></plist"].each do |source|
      assert_raises(Antares::GrammarError, source.inspect) { load(source) }
    end
    assert_equal [["Keyword", "x"]], tokens(load("\xEF\xBB\xBF \n".b + JSON.generate(grammar([{"match" => "x", "name" => "keyword"}])).b), "x")
  end

  def test_malformed_fields_are_refused
    match = {"match" => "x"}
    [
      {"scopeName" => ""}, {"scopeName" => 1}, {"scopeName" => "..."}, grammar([], repository: []), grammar([], repository: {"a" => 1}),
      grammar([], injections: []), grammar([], injections: {"source" => 1}), grammar([{"match" => 1}]), grammar([{"begin" => 1}]),
      grammar([{"begin" => "x", "end" => 1}]), grammar([{"begin" => "x", "while" => 1}]), grammar([{"include" => 1}]),
      grammar([{"include" => ""}]), grammar([match.merge("captures" => 1)]), grammar([match.merge("captures" => {"1" => {"name" => 1}})]),
      grammar([match.merge("captures" => {"1" => {"contentName" => 1}})]), grammar([match.merge("captures" => {"1" => {"patterns" => 1}})]),
      grammar([{"begin" => "x", "end" => "x", "contentName" => 1}]), grammar([{"begin" => "x", "patterns" => 1}]),
      grammar([{"begin" => "x", "end" => "x", "applyEndPatternLast" => "yes"}])
    ].each { |source| assert_raises(Antares::GrammarError, source.inspect) { load(source) } }
    long = {"match" => "x" * Antares::Grammar::MAX_REGEX_BYTES}
    assert_equal [["Text", "x"]], tokens(load(grammar([long])), "x")
    assert_raises(Antares::GrammarError) { load(grammar([]), injections: [File.join(__dir__, "fixtures/grammar/mini.tmLanguage.json")]) }
  end

  def test_lexer_tags_come_from_the_scope_name
    {"source.Ruby" => "ruby", "text.html.x y" => "x_y", "c++" => "c++"}.each do |scope, tag|
      assert_equal tag, load({"scopeName" => scope}).class.tag
    end
  end

  def test_lists_are_accepted_for_captures_and_repository_entries
    lexer = load(grammar([{"match" => "(a)(b)", "captures" => [{"name" => "string"}, {"name" => "keyword"}, "none"]}, {"include" => "#c"}],
      repository: {"c" => [{"match" => "c", "name" => "comment"}, {"match" => "d", "name" => "variable"}]}))
    assert_equal [["Keyword", "a"], ["Literal.String", "b"], ["Comment", "c"], ["Name.Variable", "d"]], tokens(lexer, "abcd")
    # Only numbers of up to three digits name a capture.
    captures = {"x" => {"name" => "string"}, "0001" => {"name" => "string"}, "001" => {"name" => "keyword"}, "2" => 5}
    assert_equal [["Keyword", "a"], ["Text", "b"]], tokens(load(grammar([{"match" => "(a)(b)", "captures" => captures}])), "ab")
  end

  def test_plist_values
    assert_equal [["Keyword", "<&é>\""]], tokens(load(plist(rule(match: "&lt;&amp;é&#62;&quot;", name: "keyword"))), "<&é>\"")
    { "<integer>+1</integer>" => true, "<integer>0</integer>" => false, "<true/>" => true, "<false/>" => false,
      "<true> </true>" => true }.each do |value, last|
      ends = rule(begin: "&lt;", end: "&gt;", name: "string", applyEndPatternLast: value,
        patterns: "<array><dict>#{rule(match: "(?&lt;=&lt;)&gt;", name: "keyword")}</dict></array>")
      kinds = tokens(load(plist(ends)), "<>").map(&:first)
      assert_equal last, kinds.include?("Keyword"), value
    end
    # Values that no rule reads can be of any type.
    others = "<real>1.5e3</real>", "<real>-2</real>", "<date>2026-01-01</date>", "<data>AA==</data>", "<array/>", "<dict/>", "<string/>", "<integer>-12</integer>"
    lexer = load(plist(rule(match: "x", name: "keyword") + others.each_with_index.map { |value, index| "<key>k#{index}</key>#{value}" }.join))
    assert_equal [["Keyword", "x"]], tokens(lexer, "x")
    apple = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist>"
    assert_equal [["Keyword", "x"]], tokens(load(plist(rule(match: "x", name: "keyword"), root: apple) + "\n"), "x")
  end

  def test_malformed_plists_are_refused
    good = rule(match: "x")
    assert load(plist(good))
    [
      plist(good + "<key>a</key>"), plist(good + "<string>a</string><string>b</string>"), plist(good + "<key>a</key><key>b</key>"),
      plist(good + "<key></key><true/>"), plist(good + good), plist(good + "text"), plist(good + "<key>a</key><integer>1.5</integer>"),
      plist(good + "<key>a</key><integer></integer>"), plist(good + "<key>a</key><integer>#{"1" * 65}</integer>"), plist(good + "<key>a</key><real>x</real>"),
      plist(good + "<key>a</key><real>1e999</real>"), plist(good + "<key>a</key><true>1</true>"), plist(good + "<key>a</key><string>&nbsp;</string>"),
      plist(good + "<key>a</key><string><true/></string>"), plist(good + "<key>a</key><set/>"), plist(good + "<key>a</key><string x=\"1\"/>"),
      plist(good, root: "<plist other=\"1\">"), plist(good, root: "<!DOCTYPE plist><plist>"), plist(good, root: "text<plist>"),
      "<plist/>", "<plist><dict/><dict/></plist>", "<dict><key>scopeName</key><string>source.a</string></dict>", "#{plist(good)}<plist><true/></plist>",
      plist(good).delete_suffix("</plist>"), plist(good).sub("</array>", "</dict>")
    ].each { |source| assert_raises(Antares::GrammarError, source) { load(source) } }
  end

  def test_lexer_limits_are_checked
    template = load(grammar([]))
    [{max_bytes: 0}, {max_bytes: -1}, {max_bytes: "x"}, {max_bytes: nil}, {max_seconds: 0}, {max_seconds: -1}, {max_seconds: Float::INFINITY},
      {max_seconds: Float::NAN}, {max_seconds: "x"}].each { |options| assert_raises(ArgumentError, options.inspect) { template.class.new(options) } }
    assert_equal [["Text", "abc"]], tokens(template.class.new(max_bytes: 3, max_seconds: "5"), "abc")
    assert_raises(Antares::ResourceLimitError) { template.class.new(max_bytes: 3).lex("abcd").to_a }
  end
end
