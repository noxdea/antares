# frozen_string_literal: true

require "test_helper"
require "etc"
require "rbconfig"
require_relative "support/lexer_compatibility"

class LexerCompatibilityTest < Minitest::Test
  def test_every_lexer_has_a_reproducible_compatibility_verdict
    tags = Rouge::Lexer.all.map(&:tag).sort
    assert_equal tags, Antares::COMPATIBILITY.keys.sort
    results = check(tags)
    assert_equal tags, results.keys.sort
    results.each do |tag, result|
      # Ruby 3.1 does not remember failed attempts, and some expressions of Rouge need seconds without that.
      next if RUBY_VERSION < "3.2" && result.dig(:failure, :reason) == "Timeout::Error"

      assert_equal Antares::COMPATIBILITY.fetch(tag), result[:strategy],
        "#{tag} changed: #{result.inspect}; regenerate script/compatibility --write for Rouge #{Rouge.version}"
      assert_equal 153 + LexerCompatibility::DISTANT_CLOSURES.length, result[:checks]
      assert_equal 0, result[:failures], tag if result[:strategy] == :incremental
    end
  end

  private

  # The lexers do not depend on each other, so every processor checks a share of them.
  def check(tags)
    program = <<~RUBY
      results = ARGV.to_h { |tag| [tag, LexerCompatibility.check(Rouge::Lexer.find(tag))] }
      $stdout.binmode.write(Marshal.dump(results))
    RUBY
    command = [RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "-rantares",
      "-r", File.expand_path("support/lexer_compatibility", __dir__), "-e", program]
    shares = tags.group_by.with_index { |_, index| index % Etc.nprocessors }.values
    shares.map { |share| IO.popen([*command, *share], "rb") }.map do |io|
      output = io.read
      io.close
      assert $?.success?, "a compatibility process failed"
      Marshal.load(output)
    end.reduce({}, :merge)
  end
end
