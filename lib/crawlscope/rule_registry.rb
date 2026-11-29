# frozen_string_literal: true

module Crawlscope
  class RuleRegistry
    attr_reader :default_codes, :rules

    def initialize(rules:, default_codes: nil)
      @rules = Array(rules)
      @default_codes = Array(default_codes).map(&:to_sym)
    end

    def self.default(site_name: nil, required_types: nil, description_min_length: Rules::Metadata::DESCRIPTION_MIN_LENGTH,
      min_visible_words: Rules::ContentQuality::MIN_VISIBLE_WORDS)
      new(
        rules: [
          Rules::Indexability.new,
          Rules::Metadata.new(site_name: site_name, description_min_length: description_min_length),
          Rules::StructuredData.new(required_types: required_types),
          Rules::Uniqueness.new,
          Rules::ContentQuality.new(min_visible_words: min_visible_words),
          Rules::Links.new
        ],
        default_codes: %i[indexability metadata structured_data uniqueness content_quality links]
      )
    end

    def codes
      @rules.map(&:code)
    end

    def rules_for(names)
      normalized_names = Array(names).flat_map { |value| value.to_s.split(",") }.map(&:strip).reject(&:empty?)
      normalized_names = @default_codes.map(&:to_s) if normalized_names.empty?

      selected_rules = @rules.select { |rule| normalized_names.include?(rule.code.to_s) }
      missing_rules = normalized_names - selected_rules.map { |rule| rule.code.to_s }
      return selected_rules if missing_rules.empty?

      raise ConfigurationError, "Unknown Crawlscope rules: #{missing_rules.join(", ")}"
    end
  end
end
