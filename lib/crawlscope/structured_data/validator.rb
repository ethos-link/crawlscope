# frozen_string_literal: true

module Crawlscope
  module StructuredData
    class Validator
      Finding = Data.define(:code, :source, :type, :errors, :paths) do
        def warning?
          %i[structured_data_unsupported_type structured_data_missing_recommended_property].include?(code)
        end
      end
      Validation = Data.define(:items, :findings)

      def initialize(schema_registry:)
        @schema_registry = schema_registry
      end

      def call(html:, required_types: [])
        items = Document.new(html: html).items
        findings = items.flat_map { |item| validate(item) }
        types = items.flat_map(&:types)
        Array(required_types).each do |requirement|
          alternatives = Array(requirement)
          next if (alternatives & types).any?

          expected = alternatives.join(" or ")
          findings << Finding.new(code: :structured_data_missing_required_type, source: "page", type: expected,
            errors: [{field: "@type", issue: "must include #{expected}", expected_types: alternatives}], paths: [])
        end
        Validation.new(items: items, findings: findings)
      end

      private

      def validate(item)
        data = item.data
        if data.is_a?(Hash) && data[:error]
          return [finding(:structured_data_parse_error, item, [{field: "parse", issue: data[:message]}])]
        end

        findings = []
        paths = missing_type_paths(data)
        unless paths.empty?
          errors = paths.map { |path| {field: "#{path}.@type", issue: "is required"} }
          findings << finding(:structured_data_missing_type, item, errors, paths)
        end
        errors = @schema_registry.validate(data)
        findings << finding(:structured_data_schema_error, item, errors) unless errors.empty?
        @schema_registry.warnings(data).group_by { |warning| [warning.fetch(:code), warning.fetch(:type)] }.each do |(code, type), warnings|
          findings << Finding.new(code: code, source: item.source, type: type, errors: warnings.map { |warning| warning.except(:code) }, paths: [])
        end
        findings
      end

      def finding(code, item, errors, paths = [])
        Finding.new(code: code, source: item.source, type: item.data["@type"] || item.source, errors: errors, paths: paths)
      end

      def missing_type_paths(data, path = "$")
        return [path] unless data.is_a?(Hash)

        graph = data["@graph"]
        graph = [] unless graph.is_a?(Array)
        paths = (data["@type"].to_s.strip.empty? && graph.empty?) ? [path] : []
        graph.each_with_index do |entry, index|
          paths.concat(missing_type_paths(entry, "#{path}.@graph[#{index}]"))
        end
        paths
      end
    end
  end
end
