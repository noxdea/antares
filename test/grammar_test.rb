# frozen_string_literal: true

require "tempfile"
require "test_helper"

class GrammarTest < Minitest::Test
  FIXTURES = File.join(__dir__, "fixtures/grammar")

  def names(lexer, source)
    lexer.lex(source).map { |token, text| [token.qualname, text] }
  end

  def with_grammar(source, suffix = ".json")
    Tempfile.create(["grammar", suffix]) do |file|
      file.binmode
      file.write(source)
      file.flush
      yield file.path
    end
  end

  def test_json_grammar_supports_repository_captures_and_dynamic_begin_end
    lexer = Antares::Grammar.load_tmlanguage(File.join(FIXTURES, "mini.tmLanguage.json"))
    source = "def hello(name) # [ignored]\n\"str {x}\\n\"\n<<END\nbody()\nEND\n"
    tokens = names(lexer, source)

    assert_kind_of Rouge::Lexer, lexer
    assert_equal "mini", lexer.class.tag
    assert_equal source, tokens.map(&:last).join
    assert_includes tokens, ["Keyword", "def"]
    assert_includes tokens, ["Name.Function", "hello"]
    assert_includes tokens, ["Punctuation", "\""]
    assert tokens.any? { |token, text| token == "Comment" && text.include?("[ignored]") }
    assert tokens.any? { |token, text| token == "Literal.String" && text.include?("body()") }
    assert tokens.any? { |token, text| token == "Literal.String.Escape" && text == "\\n" }
  end

  def test_xml_plist_preserves_utf8_crlf_and_scope_mapping
    lexer = Antares::Grammar.load_tmlanguage(File.join(FIXTURES, "mini.tmLanguage.plist"))
    source = "TRUE\r\n\"é{}\"\r\n{}\r\n"
    tokens = names(lexer, source)

    assert_equal "miniplist", lexer.class.tag
    assert_equal source, tokens.map(&:last).join
    assert_includes tokens, ["Keyword.Constant", "TRUE"]
    assert tokens.any? { |token, text| token == "Literal.String" && text.include?("é{}") }
    assert_equal 1, tokens.count { |token, text| token == "Punctuation" && text == "{}" }

    xml = "<plist><dict><key>scopeName</key><string><![CDATA[source.cdata]]></string>" \
      "<key>patterns</key><array><dict><key>match</key><string><![CDATA[&]]></string>" \
      "</dict></array></dict></plist>"
    with_grammar(xml, ".plist") do |path|
      loaded = Antares::Grammar.load_tmlanguage(path)
      assert_equal "&", loaded.lex("&").map { |_token, text| text }.join
    end
  end

  def test_loaded_lexer_integrates_with_structure_and_edit_invalidation
    lexer = Antares::Grammar.load_tmlanguage(File.join(FIXTURES, "mini.tmLanguage.json"))
    lines = ["call(value) # [ignored]\n", "\"{ignored}\"\n"]
    highlighter = Antares::Highlighter.new(lexer: lexer, lines: ->(index) { lines[index] },
      line_count: -> { lines.length }, max_seconds: 2)
    structure = highlighter.structure

    assert_equal [[0, 4, 0, 10, 0, "()"]], structure.brackets.map(&:values)
    lines[0] = "call[value] # (ignored)\n"
    highlighter.edit(from_line: 0, removed: 1, inserted: 1)
    assert_same structure, highlighter.structure
    assert_equal [[0, 4, 0, 10, 0, "[]"]], structure.brackets.map(&:values)
  end

  def test_loaded_lexer_resource_limit_falls_back_to_complete_plain_text
    template = Antares::Grammar.load_tmlanguage(File.join(FIXTURES, "mini.tmLanguage.json"))
    lexer = template.class.new(max_bytes: 4)
    lines = ["complete text\n"]
    highlighter = Antares::Highlighter.new(lexer: lexer, lines: ->(index) { lines[index] },
      line_count: -> { lines.length })

    assert_equal "complete text\n", highlighter.tokens_for(0).map(&:last).join
    assert_match(/source exceeds/, highlighter.fallback_reason)
    refute Antares::Grammar.respond_to?(:parse)
  end

  def test_rejects_unsupported_or_malformed_grammar_constructs
    invalid = [
      {"patterns" => []},
      {"scopeName" => "source.bad", "patterns" => {}},
      {"scopeName" => "source.bad", "patterns" => ["x"]},
      {"scopeName" => "source.bad", "patterns" => [{"match" => "["}]},
      {"scopeName" => "source.bad", "patterns" => [{"match" => "x", "name" => 1}]},
      {"scopeName" => "source.bad", "patterns" => [{"begin" => "x", "end" => "("}]}
    ]
    invalid.each do |grammar|
      with_grammar(JSON.generate(grammar)) do |path|
        assert_raises(Antares::GrammarError) { Antares::Grammar.load_tmlanguage(path) }
      end
    end

    with_grammar("{\"scopeName\":\"source.bad\",\"scopeName\":\"source.other\"}") do |path|
      assert_raises(Antares::GrammarError) { Antares::Grammar.load_tmlanguage(path) }
    end
    with_grammar("\xFF".b) do |path|
      assert_raises(Antares::GrammarError) { Antares::Grammar.load_tmlanguage(path) }
    end
    with_grammar("<!DOCTYPE plist [<!ENTITY x 'boom'>]><plist><string>&x;</string></plist>", ".plist") do |path|
      assert_raises(Antares::GrammarError) { Antares::Grammar.load_tmlanguage(path) }
    end
    with_grammar("<plist><dict><key>scopeName</key><string>source.bad</string><key>patterns</key><true>yes</true></dict></plist>", ".plist") do |path|
      assert_raises(Antares::GrammarError) { Antares::Grammar.load_tmlanguage(path) }
    end
  end

  def test_self_and_base_includes_reenter_root_patterns
    %w[$self $base].each do |target|
      grammar = {"scopeName" => "source.recursive", "patterns" => [
        {"match" => "\\bword\\b", "name" => "keyword"},
        {"begin" => "\\(", "end" => "\\)", "patterns" => [{"include" => target}]}
      ]}
      with_grammar(JSON.generate(grammar)) do |path|
        tokens = names(Antares::Grammar.load_tmlanguage(path), "(word)")
        assert_includes tokens, ["Keyword", "word"]
        assert_equal "(word)", tokens.map(&:last).join
      end
    end
  end

  def test_apply_end_pattern_last_gives_nested_pattern_tie_priority
    grammar = {"scopeName" => "source.end-last", "patterns" => [{
      "begin" => "<", "end" => ">", "name" => "string", "applyEndPatternLast" => true,
      "endCaptures" => {"0" => {"name" => "punctuation"}},
      "patterns" => [{"match" => "(?<=<)>", "name" => "keyword"}]
    }]}
    with_grammar(JSON.generate(grammar)) do |path|
      tokens = names(Antares::Grammar.load_tmlanguage(path), "<>>")
      assert_includes tokens, ["Keyword", ">"]
      assert_equal 1, tokens.count { |token, text| token == "Punctuation" && text == ">" }
    end
  end

  def test_bounds_file_nesting_include_recursion_and_runtime_progress
    with_grammar(" " * (Antares::Grammar::MAX_BYTES + 1)) do |path|
      assert_raises(Antares::ResourceLimitError) { Antares::Grammar.load_tmlanguage(path) }
    end

    oversized_regex = {"scopeName" => "source.regex", "patterns" => [
      {"match" => "x" * (Antares::Grammar::MAX_REGEX_BYTES + 1)}
    ]}
    with_grammar(JSON.generate(oversized_regex)) do |path|
      assert_raises(Antares::ResourceLimitError) { Antares::Grammar.load_tmlanguage(path) }
    end

    too_many_rules = {"scopeName" => "source.rules", "patterns" =>
      Array.new(Antares::Grammar::MAX_RULES + 1) { {"match" => "x"} }}
    with_grammar(JSON.generate(too_many_rules)) do |path|
      assert_raises(Antares::ResourceLimitError) { Antares::Grammar.load_tmlanguage(path) }
    end

    nested = {"patterns" => []}
    Antares::Grammar::MAX_DEPTH.times { nested = {"patterns" => [nested]} }
    nested["scopeName"] = "source.deep"
    with_grammar(JSON.generate(nested, max_nesting: false)) do |path|
      assert_raises(Antares::ResourceLimitError, Antares::GrammarError) { Antares::Grammar.load_tmlanguage(path) }
    end

    xml = "<plist>#{'<array>' * Antares::Grammar::MAX_DEPTH}<string>x</string>" \
      "#{'</array>' * Antares::Grammar::MAX_DEPTH}</plist>"
    with_grammar(xml, ".plist") do |path|
      assert_raises(Antares::ResourceLimitError) { Antares::Grammar.load_tmlanguage(path) }
    end

    recursive = {"scopeName" => "source.recursive", "patterns" => [{"include" => "#a"}],
      "repository" => {"a" => {"include" => "#b"}, "b" => {"include" => "#a"}}}
    with_grammar(JSON.generate(recursive)) do |path|
      lexer = Antares::Grammar.load_tmlanguage(path)
      assert_raises(Antares::ResourceLimitError) { lexer.lex("x").to_a }
    end

    repository = {}
    rule = {"match" => "x"}
    14.times do |index|
      repository["level#{index}"] = rule
      rule = {"patterns" => [
        {"include" => "#level#{index}"}, {"include" => "#level#{index}"}
      ]}
    end
    expansion = {"scopeName" => "source.expansion", "patterns" => rule["patterns"],
      "repository" => repository}
    with_grammar(JSON.generate(expansion)) do |path|
      lexer = Antares::Grammar.load_tmlanguage(path)
      assert_raises(Antares::ResourceLimitError) { lexer.lex("x").to_a }
    end

    contexts = {"scopeName" => "source.contexts", "patterns" => [
      {"begin" => "x", "end" => "z", "patterns" => [{"include" => "$self"}]}
    ]}
    with_grammar(JSON.generate(contexts)) do |path|
      lexer = Antares::Grammar.load_tmlanguage(path)
      assert_raises(Antares::ResourceLimitError) { lexer.lex("x" * 300).to_a }
    end

    # As in TextMate, a rule that makes no progress ends the work on its line.
    assert_equal [["Text", "xy\n"], ["Keyword", "y"]], lex([
      {"match" => "(?=x)", "name" => "string"}, {"match" => "y", "name" => "keyword"}
    ], "xy\ny")
    assert_equal [["Literal.String", "xx"]], lex([
      {"begin" => "(?=x)", "end" => "(?=x)", "name" => "string"}
    ], "xx")
  end

  def test_bounds_regex_execution_and_validates_capture_indexes
    slow_rules = Array.new(50) { |index| {"match" => "never#{index}"} }
    slow_rules << {"match" => "."}
    grammar = {"scopeName" => "source.slow", "patterns" => slow_rules}
    with_grammar(JSON.generate(grammar)) do |path|
      template = Antares::Grammar.load_tmlanguage(path)
      lexer = template.class.new(max_seconds: 0.0001)
      assert_raises(Antares::ResourceLimitError) { lexer.lex("x" * 100_000).to_a }
    end

    endless = {"scopeName" => "source.capture", "patterns" => [
      {"match" => ".+", "captures" => {"0" => {"patterns" => [{"include" => "$self"}]}}}
    ]}
    with_grammar(JSON.generate(endless)) do |path|
      lexer = Antares::Grammar.load_tmlanguage(path)
      assert_raises(Antares::ResourceLimitError) { lexer.lex("x").to_a }
    end
  end

  def test_hostile_expressions_load_or_fail_quickly
    ["(?<=(x|a*)" * 200 + ")" * 200, "\\x{61}" + "[" * 30_000 + "a" + "]" * 30_000, "\\x{61}" + "[a[b" * 1_000,
      "b(?<=((((a|b){9}){9}){9}){9})", "b(?<=a{0,100000}b?)"].each do |source|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      begin
        lex([{"match" => source}], "ab")
      rescue Antares::GrammarError
        nil
      end
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
    end
  end

  def test_captures_are_retokenized_with_their_own_patterns
    lexer = Antares::Grammar.load_tmlanguage(File.join(FIXTURES, "captures.tmLanguage.json"))
    tokens = names(lexer, "func add(a int, b int) int\n")

    assert_equal [["Keyword", "func"], ["Text", " "], ["Name.Function", "add"], ["Punctuation", "("],
      ["Name.Variable", "a"], ["Text", " "], ["Keyword.Type", "int"], ["Punctuation", ","], ["Text", " "],
      ["Name.Variable", "b"], ["Text", " "], ["Keyword.Type", "int"], ["Punctuation", ")"], ["Text", " "],
      ["Keyword.Type", "int"], ["Text", "\n"]], merge(tokens)
  end

  def test_expressions_match_within_one_line
    lexer = Antares::Grammar.load_tmlanguage(File.join(FIXTURES, "captures.tmLanguage.json"))

    assert_equal [["Text", "'one\ntwo'\n"]], merge(names(lexer, "'one\ntwo'\n"))
    assert_equal [["Generic.Heading", "---\n"], ["Text", "x\n---\n"]], merge(names(lexer, "---\nx\n---\n"))
    assert_equal [["Punctuation", "<"], ["Name.Class", "tag"], ["Text", " tag "], ["Punctuation", ">"]],
      merge(names(lexer, "<tag tag >"))
  end

  def test_scopes_without_a_token_type_keep_the_enclosing_type
    lexer = Antares::Grammar.load_tmlanguage(File.join(FIXTURES, "captures.tmLanguage.json"))

    assert_equal [["Comment", "# see [link]"]], merge(names(lexer, "# see [link]"))
  end

  def test_while_rules_stay_open_as_long_as_lines_match
    rules = [{"begin" => "^> ", "while" => "^(>) ", "name" => "comment",
      "whileCaptures" => {"1" => {"name" => "keyword"}},
      "patterns" => [{"begin" => "\"", "end" => "\"", "name" => "string"}]}]

    assert_equal [["Comment", "> a "], ["Literal.String", "\"b\n"], ["Keyword", ">"], ["Comment", " "],
      ["Literal.String", "c\n"], ["Text", "d \"e\n"]], lex(rules, "> a \"b\n> c\nd \"e\n")
  end

  def test_a_nested_repository_hides_the_outer_one
    grammar = {"repository" => {"word" => {"match" => "\\w+", "name" => "keyword"}}}
    rules = [{"begin" => "\\(", "end" => "\\)", "patterns" => [{"include" => "#word"}],
      "repository" => {"word" => {"match" => "\\w+", "name" => "string"}}}, {"include" => "#word"}, {"include" => "#missing"}]

    assert_equal [["Keyword", "a"], ["Text", "("], ["Literal.String", "b"], ["Text", ")"]], lex(rules, "a(b)", **grammar)
  end

  def test_other_grammars_are_read_by_scope_name_when_the_text_needs_them
    inner = {"scopeName" => "source.inner", "patterns" => [{"match" => "x", "name" => "keyword"}, {"include" => "$base"}],
      "repository" => {"y" => {"match" => "y", "name" => "string"}}}
    rules = [{"begin" => "<", "end" => ">", "patterns" => [{"include" => "source.inner"}]},
      {"include" => "source.inner#y"}, {"match" => "z", "name" => "comment"}]

    with_grammar(JSON.generate(inner)) do |path|
      requested = []
      grammars = ->(scope) { requested << scope; path if scope == "source.inner" }
      assert_equal [["Text", "x<"], ["Keyword", "x"], ["Comment", "z"], ["Text", ">x"], ["Literal.String", "y"]],
        lex(rules, "x<xz>xy", options: {grammars: grammars})
      assert_equal ["source.inner"], requested.uniq
    end
    # Without the other grammar its rules do not apply.
    assert_equal [["Text", "x<x"], ["Comment", "z"], ["Text", ">xy"]], lex(rules, "x<xz>xy")
    assert_raises(ArgumentError) { lex(rules, "x", options: {grammars: 1}) }
  end

  def test_injections_apply_where_their_selector_matches
    grammar = {"injections" => {"L:string.quoted - string.quoted.raw" => {"patterns" => [{"match" => "%\\w", "name" => "keyword"}]},
      "string.quoted.raw" => {"patterns" => [{"match" => "!", "name" => "comment"}]}}}
    rules = [{"begin" => "\"", "end" => "\"", "name" => "string.quoted.double"},
      {"begin" => "'", "end" => "'", "name" => "string.quoted.raw"}]
    expected = [["Text", "%a "], ["Literal.String", "\""], ["Keyword", "%b"], ["Literal.String", "!\""], ["Text", " "],
      ["Literal.String", "'%c"], ["Comment", "!"], ["Literal.String", "'"]]
    assert_equal expected, lex(rules, "%a \"%b!\" '%c!'", **grammar)

    injected = {"scopeName" => "source.injected", "injectionSelector" => "L:(string.quoted.double | comment), source.none",
      "patterns" => [{"match" => "\\d", "name" => "constant.numeric"}]}
    with_grammar(JSON.generate(injected)) do |path|
      assert_equal [["Text", "1"], ["Literal.String", "\"a"], ["Literal.Number", "2"], ["Literal.String", "\"'3'"]],
        lex(rules, "1\"a2\"'3'", options: {injections: [path]})
    end
  end

  def test_scope_names_can_hold_matched_text
    rules = [{"begin" => "<(\\w+)>", "end" => "</\\1>", "name" => "${1:/downcase}.tag", "contentName" => "meta.$1"},
      {"match" => "(\\w+)=(\\w+)", "captures" => {"2" => {"name" => "$1.value"}}}]

    assert_equal [["Literal.String", "<String>a</b></String>"], ["Text", "keyword="], ["Keyword", "x"]],
      lex(rules, "<String>a</b></String>keyword=x")
  end

  def test_oniguruma_syntax_that_ruby_reads_differently
    {
      "(?<=^\\s*)a" => ["  a a", "  [a] a"], "(?<!x\\s*)a" => ["x  a a", "x  a [a]"],
      "b|(?<=(?:^|[^$_])import) a" => ["import a", "import[ a]"], "b|(?<=<\\s*)a" => ["<   a", "<   [a]"],
      "(?<=(x|yy)+)a(b)" => ["yyxab", "yyx[ab]"],
      "(?<a-b>a)(b)\\k<a-b>" => ["aba", "[aba]"], "[\\x{61}-\\x{7fffffff}]" => ["a", "[a]"], "\\w+" => ["né", "[né]"],
      "a\\N" => ["aNb", "[aN]b"], "a\\O" => ["ab", "[ab]"], "ab{1,0}" => ["abb", "[ab]b"], "a\\z" => ["a", "a"],
      "(?x) a # (b\n c" => ["ac", "[ac]"], "]" => ["]", "[]]"]
    }.each do |source, (text, expected)|
      assert_silent do
        marked = lex([{"match" => source, "name" => "keyword"}], text)
          .map { |type, part| type == "Keyword" ? "[#{part}]" : part }.join
        assert_equal expected, marked, source
      end
    end
    assert_equal [["Text", "a<"], ["Keyword", "a"], ["Text", "a"]], lex([
      {"begin" => "<", "end" => ">", "patterns" => [{"match" => "(?<=\\G\\s?)a", "name" => "keyword"}]}
    ], "a<aa")
    # Numbers still refer to the same groups.
    assert_equal [["Text", "yya"], ["Keyword", "b"]],
      lex([{"match" => "c|(?<=(x|yy))a(b)", "captures" => {"2" => {"name" => "keyword"}}}], "yyab")
    # An expression that has no equivalent leaves the others at work.
    assert_equal [["Text", "aa"], ["Keyword", "b"]],
      lex([{"match" => "(a)(?<=\\1)", "name" => "string"}, {"match" => "b", "name" => "keyword"}], "aab")
  end

  def test_inner_captures_without_a_type_keep_the_one_around_them
    rules = [{"match" => "(\"(\\w)(\\d)\")", "captures" => {"1" => {"name" => "string"}, "2" => {"name" => "meta.x"},
      "3" => {"name" => "constant.numeric"}}}]

    assert_equal [["Literal.String", "\"a"], ["Literal.Number", "1"], ["Literal.String", "\""]], lex(rules, "\"a1\"")
  end

  # Ruby has only look-behinds of a fixed length, so the text before each place is searched by itself here.
  def test_look_behinds_of_any_length_match_where_the_text_before_does
    random = Random.new(2)
    texts = ["c", "aac", "abcc"] + Array.new(60) { Array.new(random.rand(2..9)) { %w[a a b b c d].sample(random: random) }.join }
    ["ab*", "a+", "a?b", "(?:a|bb)", "(a|bb)+", "a{2,}", "a{1,3}b", "a{2}", "a{,2}b", "(?:a|b){2}", "(?:a|bd){1,2}", "(?:ab?|d)*b", "^a*", "^(?:a|bb)?",
      "(?:(?<=d)a|bb)", "[ab]+d?", "\\w{3,4}", "(?i:A|BB)", "a|bb|", "(?:a|b(?:d|a+))"].each do |body|
      %w[= !].each do |kind|
        # The second form keeps the look-behind inside the expression.
        ["(?<#{kind}#{body})c", "(?:(?<#{kind}#{body})c|never)"].each do |source|
          with_grammar(JSON.generate("scopeName" => "source.test", "patterns" => [{"match" => source, "name" => "keyword"}])) do |path|
            lexer = Antares::Grammar.load_tmlanguage(path)
            wrong = texts.reject do |text|
              marked = names(lexer, text).map { |type, part| type == "Keyword" ? part.upcase : part }.join
              marked == text.gsub("c") { $`.match?(/(?:#{body})\z/) == (kind == "=") ? "C" : "c" }
            end
            assert_empty wrong, source
          end
        end
      end
    end
  end

  def test_an_expression_in_doubt_costs_only_its_own_rule
    rules = [{"match" => "b", "name" => "comment"}]
    ["(?<=a(?=c))c", "(?<=(?:a|b){40})c", "(?<=((a|b|cd){4}){4})c"].each do |source|
      assert_equal [["Text", "a"], ["Comment", "b"], ["Text", "c"]], lex([{"match" => source, "name" => "keyword"}] + rules, "abc"), source
    end
    ["(", "a)", "[", "\\x{61}[", "(?<=a", "\\x{61}("].each do |source|
      assert_raises(Antares::GrammarError, source) { lex([{"match" => source}], "a") }
    end
  end

  def test_the_start_of_the_document_and_the_end_of_the_last_match
    rules = [{"match" => "\\Aa", "name" => "keyword"}, {"match" => "\\Gb", "name" => "string"}]
    assert_equal [["Keyword", "a"], ["Text", "b\nab"]], lex(rules, "ab\nab")
    quoted = [{"begin" => "<", "end" => "\\G>|;", "name" => "string", "patterns" => [{"match" => "\\Ga", "name" => "keyword"}]}]
    assert_equal [["Literal.String", "<"], ["Keyword", "a"], ["Literal.String", "a>;"], ["Text", ">"], ["Literal.String", "<>"], ["Text", "a"]],
      lex(quoted, "<aa>;><>a")
  end

  def test_an_end_can_repeat_what_the_begin_matched
    heredoc = [{"begin" => "<<(.*?),", "end" => "\\1", "name" => "string"}]
    # Characters with a meaning in expressions stand for themselves.
    ["A", "a.c", "a|", "(", "[", "]", "{2}", "+", "?", "*", "^", "$", "\\", "}", ")"].each do |mark|
      assert_equal [["Literal.String", "<<#{mark},abc#{mark}"], ["Text", "x"]], lex(heredoc, "<<#{mark},abc#{mark}x"), mark
    end
    # A group that did not take part stands for nothing.
    assert_equal [["Literal.String", "<!"], ["Text", "!"]], lex([{"begin" => "<(a)?", "end" => "\\1!", "name" => "string"}], "<!!")
    long = "a" * (Antares::Grammar::MAX_REGEX_BYTES + 1)
    assert_raises(Antares::ResourceLimitError) { lex([{"begin" => "<(a*)", "end" => "\\1"}], "<#{long}", options: {}) }
    assert_raises(Antares::GrammarError) { lex([{"begin" => "<(\\d+)", "end" => "(?<n\\1x>a", "name" => "string"}], "<1") }
  end

  def test_names_take_the_matched_text
    values = {"$1" => "Keyword", "${1:/downcase}" => "Keyword", "${1:/upcase}" => "Keyword", "$2" => "Text", "$9" => "Text", "x.$1" => "Text", "$1.$2" => "Keyword"}
    values.each { |name, type| assert_equal [[type, "keyword"]], lex([{"match" => "(\\.*\\w+)(\\d)?", "name" => name}], "keyword"), name }
    # Dots in front would make an empty part of the name.
    assert_equal [["Keyword", "..keyword"]], lex([{"match" => "(\\.*\\w+)", "name" => "$1"}], "..keyword")
    {"$1" => "Xy", "${1:/downcase}" => "xy", "${1:/upcase}" => "XY"}.each do |name, scope|
      %w[Xy xy XY].each do |selector|
        found = lex([{"begin" => "<(\\w+)", "end" => ">", "name" => name}], "<Xy.>", "injections" => {selector => {"patterns" => [{"match" => "\\.", "name" => "keyword"}]}})
        assert_equal selector == scope, found.include?(["Keyword", "."]), "#{name} for #{selector}"
      end
    end
  end

  def test_selectors
    inside = "source.test", "string.quoted.double", "meta.block"
    {"string" => true, "string.quoted" => true, "str" => false, "string.double" => false, "comment" => false, "source.test meta" => true,
      "meta source" => false, "source string.quoted meta.block" => true, "string string" => false, "comment, meta" => true, "comment, keyword" => false,
      "(comment | string)" => true, "(comment, string)" => true, "(comment | keyword) meta" => false, "(comment | string) meta" => true,
      "string - comment" => true, "string - meta" => false, "string - (comment | meta)" => false, "string - (comment string)" => true, "- comment" => true,
      "string -" => false, "(string" => true, "(string | comment" => true, "(comment" => false, "R:string" => true, "L:comment" => false,
      "string) x" => true, "string - - string" => true, "source.test - string meta" => false, "source.test - meta string" => true}.each do |selector, applies|
      rules = [{"begin" => "<", "end" => ">", "name" => inside[1], "contentName" => inside[2]}]
      injections = {"injections" => {selector => {"patterns" => [{"match" => "x", "name" => "keyword"}]}}}
      assert_equal applies ? "Keyword" : "Literal.String", lex(rules, "<x>", **injections).find { |_, part| part.include?("x") }.first, selector
    end
  end

  def test_the_first_and_most_urgent_match_wins
    text = "ab"
    rule = ->(match, name) { {"match" => match, "name" => name} }
    {"L:source" => "Keyword", "source" => "Literal.String", "R:source" => "Literal.String"}.each do |selector, type|
      found = lex([rule.("a", "string")], text, "injections" => {selector => {"patterns" => [rule.("a", "keyword")]}})
      assert_equal [[type, "a"], ["Text", "b"]], found, selector
    end
    # An earlier match wins whatever the priority.
    assert_equal [["Literal.String", "ab"]], lex([rule.("ab", "string")], text, "injections" => {"L:source" => {"patterns" => [rule.("b", "keyword")]}})
    assert_equal [["Keyword", "a"], ["Literal.String", "b"]], lex([rule.("b", "string")], text, "injections" => {"source" => {"patterns" => [rule.("a", "keyword")]}})
    two = {"source" => {"patterns" => [rule.("b", "keyword")]}, "source.test" => {"patterns" => [rule.("ab", "comment")]}}
    assert_equal [["Comment", "ab"]], lex([], text, "injections" => two)
    assert_equal [["Literal.String", "a"], ["Keyword", "b"]], lex([rule.("b", "keyword"), rule.("a", "string"), rule.("ab", "comment")], text)
  end

  def test_captures_stay_in_order_and_inside_the_line
    rule = ->(match, names) { [{"match" => match, "name" => "comment", "captures" => names.transform_values { |name| {"name" => name} }}] }
    assert_equal [["Comment", "a"], ["Keyword", "b"], ["Comment", "c"]], lex(rule.("a(b)c", "1" => "keyword"), "abc")
    assert_equal [["Keyword", "a"], ["Literal.String", "b"], ["Keyword", "c"]], lex(rule.("(a(b)c)", "1" => "keyword", "2" => "string"), "abc")
    assert_equal [["Keyword", "a"], ["Literal.String", "b"], ["Comment", "c"]], lex(rule.("(a)(b)c", "1" => "keyword", "2" => "string"), "abc")
    assert_equal [["Comment", "ab"]], lex(rule.("(x)?a()b", "1" => "keyword", "2" => "string", "7" => "keyword"), "ab")
    # A group in a look-ahead can reach beyond the match.
    assert_equal [["Comment", "a"], ["Keyword", "bc"], ["Text", "d"]], lex(rule.("a(?=(bc))", "1" => "keyword"), "abcd")
    assert_equal [["Comment", "a"], ["Text", "bcd"]], lex(rule.("a(?=b(c))", "1" => "keyword"), "abcd")
  end

  def test_includes_that_lead_nowhere_are_left_out
    keyword = {"match" => "x", "name" => "keyword"}
    [[{"include" => "#none"}], [{"include" => "source.none"}], [{"include" => "source.none#x"}],
      [{"begin" => "x", "end" => "x", "name" => "string", "patterns" => [{"include" => "#none"}]}],
      [{"begin" => "x", "end" => "x", "name" => "string", "patterns" => [{"patterns" => [{"include" => "#none"}]}]}]].each do |rules|
      assert_equal [["Keyword", "x"]], lex(rules + [keyword], "x"), rules.inspect
    end
    some = {"begin" => "x", "end" => "y", "name" => "string", "patterns" => [{"include" => "#none"}, {"match" => "z", "name" => "comment"}]}
    assert_equal [["Literal.String", "x"], ["Comment", "z"], ["Literal.String", "y"]], lex([some, keyword], "xzy")
    # Patterns that hold themselves are read once.
    loops = {"repository" => {"a" => {"patterns" => [{"include" => "#a"}, {"include" => "#b"}]}, "b" => {"patterns" => [{"include" => "#a"}, keyword]}}}
    assert_equal [["Keyword", "x"]], lex([{"include" => "#a"}], "x", **loops)
  end

  def lex(rules, text, options: {}, **grammar)
    with_grammar(JSON.generate({"scopeName" => "source.test", "patterns" => rules}.merge(grammar.transform_keys(&:to_s)))) do |path|
      tokens = names(Antares::Grammar.load_tmlanguage(path, **options), text)
      assert_equal text, tokens.map(&:last).join
      merge(tokens)
    end
  end

  def merge(tokens)
    tokens.each_with_object([]) do |(type, text), merged|
      merged.last&.first == type ? merged.last[1] += text : merged << [type, text]
    end
  end
end
