# frozen_string_literal: true

require "json-schema"

JSON::Validator.use_multi_json = false

module Crawlscope
  module StructuredData
    class SchemaValidation
      def initialize(schemas)
        @schemas = schemas
      end

      def call(item)
        case item
        when Array then item.flat_map { |entry| call(entry) }
        when Hash then graph_errors(item) + typed_errors(item)
        else []
        end
      rescue JSON::Schema::ValidationError => error
        type = item["@type"] if item.is_a?(Hash)
        [{field: "unknown", issue: error.message, type: type}]
      end

      private

      def graph_errors(item)
        graph = item["@graph"]
        return [] unless graph.is_a?(Array)

        graph.flat_map do |node|
          call(inherit_context(node, item))
        end
      end

      def inherit_context(node, parent)
        return node unless node.is_a?(Hash) && parent.key?("@context") && !node.key?("@context")

        node.merge("@context" => parent["@context"])
      end

      def typed_errors(item)
        type = item["@type"]
        case type
        when nil then []
        when Array
          type.flat_map { |entry| call(item.except("@graph").merge("@type" => entry)) }
        else
          schema_errors(item, type)
        end
      end

      def schema_errors(item, type)
        schema = @schemas[type.to_s]
        return [] unless schema

        JSON::Validator.fully_validate(schema, item, errors_as_objects: true).map do |error|
          error_details(error, item, type)
        end
      end

      def error_details(error, item, type)
        fragment = error[:fragment]
        details = {field: fragment.to_s.sub("#/", ""), issue: error[:message], type: type}
        if %w[MaxLength MinLength].include?(error[:failed_attribute])
          value = value_at_fragment(item, fragment)
          details[:length] = value.length if value.is_a?(String)
        end
        details
      end

      def value_at_fragment(item, fragment)
        fragment.to_s.delete_prefix("#/").split("/").reduce(item) do |value, key|
          case value
          when Hash
            value[key]
          when Array
            value[key.to_i] if key.match?(/\A\d+\z/)
          end
        end
      end
    end
  end
end
