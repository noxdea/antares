# frozen_string_literal: true

require "test_helper"
require_relative "support/lexer_compatibility"

class LexerCompatibilityTest < Minitest::Test
  def test_every_lexer_has_a_reproducible_compatibility_verdict
    lexers = Rouge::Lexer.all.sort_by(&:tag)
    assert_equal lexers.map(&:tag), Antares::COMPATIBILITY.keys.sort
    lexers.each do |lexer|
      result = LexerCompatibility.check(lexer)
      # Ruby 3.1 does not remember failed attempts, and some expressions of Rouge need seconds without that.
      next if RUBY_VERSION < "3.2" && result.dig(:failure, :reason) == "Timeout::Error"

      assert_equal Antares::COMPATIBILITY.fetch(lexer.tag), result[:strategy],
        "#{lexer.tag} changed: #{result.inspect}; regenerate script/compatibility --write for Rouge #{Rouge.version}"
      assert_equal 153 + LexerCompatibility::DISTANT_CLOSURES.length, result[:checks]
      assert_equal 0, result[:failures], lexer.tag if result[:strategy] == :incremental
    end
  end
end
