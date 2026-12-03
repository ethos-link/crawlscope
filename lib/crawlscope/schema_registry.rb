# frozen_string_literal: true

require "json-schema"

JSON::Validator.use_multi_json = false

module Crawlscope
  class SchemaRegistry
    def initialize(schemas: {})
      @schemas = schemas.transform_keys(&:to_s).dup
    end

    def self.default
      new(schemas: Schemas.schemas)
    end

    def dup
      self.class.new(schemas: deep_copy(@schemas))
    end

    def fetch(type)
      @schemas.fetch(type.to_s)
    end

    def register(type, schema)
      @schemas[type.to_s] = schema
      self
    end

    def registered?(type)
      @schemas.key?(type.to_s)
    end

    def validate(item)
      if item.is_a?(Array)
        return item.flat_map { |entry| validate(entry) }
      end

      errors = graph_errors(item)

      type = item.is_a?(Hash) ? item["@type"] : nil
      return errors if type.nil?

      if type.is_a?(Array)
        return errors + type.flat_map { |entry| validate(item.except("@graph").merge("@type" => entry)) }
      end

      schema = @schemas[type.to_s]
      return errors if schema.nil?

      JSON::Validator.fully_validate(schema, item, errors_as_objects: true).each do |error|
        details = {
          field: error[:fragment].to_s.sub("#/", ""),
          issue: error[:message],
          type: type
        }
        if %w[MaxLength MinLength].include?(error[:failed_attribute])
          value = value_at_fragment(item, error[:fragment])
          details[:length] = value.length if value.is_a?(String)
        end
        errors << details
      end

      errors
    rescue JSON::Schema::ValidationError => error
      [{field: "unknown", issue: error.message, type: type}]
    end

    # Warnings are separate from schema errors: unsupported types and missing
    # recommendations do not make the document invalid.
    def warnings(item)
      return item.flat_map { |entry| warnings(entry) } if item.is_a?(Array)
      return [] unless item.is_a?(Hash)

      findings = warnings(item["@graph"])
      Array(item["@type"]).each do |type|
        schema = @schemas[type.to_s]
        unless schema
          findings << {code: :structured_data_unsupported_type, field: "@type", type: type, issue: "has no registered validation schema"}
          next
        end

        findings.concat(recommendation_warnings(item, schema, type))
        if type == "Dataset" && item.key?("distribution") && registered?("DataDownload")
          downloads = item["distribution"].is_a?(Array) ? item["distribution"] : [item["distribution"]]
          downloads.grep(Hash).each do |download|
            findings.concat(recommendation_warnings(download, fetch("DataDownload"), "DataDownload"))
          end
        end
      end
      findings
    end

    def to_h
      @schemas.dup
    end

    private

    def graph_errors(item)
      return [] unless item.is_a?(Hash) && item["@graph"].is_a?(Array)

      item["@graph"].flat_map do |node|
        if node.is_a?(Hash) && item.key?("@context") && !node.key?("@context")
          node = node.merge("@context" => item["@context"])
        end
        validate(node)
      end
    end

    def recommendation_warnings(item, schema, type)
      Array(schema[:recommended] || schema["recommended"]).filter_map do |property|
        value = item[property.to_s]
        missing = value.nil? || (value.respond_to?(:empty?) && value.empty?) || (value.is_a?(String) && value.strip.empty?)
        next unless missing

        {code: :structured_data_missing_recommended_property, field: property.to_s, type: type, issue: "is recommended"}
      end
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

    def deep_copy(value)
      case value
      when Hash
        value.each_with_object({}) do |(key, entry), copy|
          copy[key] = deep_copy(entry)
        end
      when Array
        value.map { |entry| deep_copy(entry) }
      else
        value
      end
    end
  end
end
