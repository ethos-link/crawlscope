# frozen_string_literal: true

module Crawlscope
  module StructuredData
    class SchemaRecommendations
      def initialize(schemas)
        @schemas = schemas
      end

      def call(item)
        case item
        when Array then item.flat_map { |entry| call(entry) }
        when Hash then call(item["@graph"]) + Array(item["@type"]).flat_map { |type| warnings_for_type(item, type) }
        else []
        end
      end

      private

      def warnings_for_type(item, type)
        schema = @schemas[type.to_s]
        return [{code: :structured_data_unsupported_type, field: "@type", type: type, issue: "has no registered validation schema"}] unless schema

        warnings = recommendations(item, schema, type)
        warnings.concat(download_warnings(item["distribution"])) if type == "Dataset"
        warnings
      end

      def download_warnings(distribution)
        schema = @schemas["DataDownload"]
        return [] unless schema

        downloads = distribution.is_a?(Array) ? distribution : [distribution]
        downloads.grep(Hash).flat_map { |download| recommendations(download, schema, "DataDownload") }
      end

      def recommendations(item, schema, type)
        Array(schema[:recommended] || schema["recommended"]).filter_map do |property|
          field = property.to_s
          next unless missing?(item[field])

          {code: :structured_data_missing_recommended_property, field: field, type: type, issue: "is recommended"}
        end
      end

      def missing?(value)
        return true if value.nil?
        return value.strip.empty? if value.is_a?(String)

        value.respond_to?(:empty?) && value.empty?
      end
    end
  end
end
