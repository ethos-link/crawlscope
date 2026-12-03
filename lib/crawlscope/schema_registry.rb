# frozen_string_literal: true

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
      StructuredData::SchemaValidation.new(@schemas).call(item)
    end

    def warnings(item)
      StructuredData::SchemaRecommendations.new(@schemas).call(item)
    end

    def to_h
      @schemas.dup
    end

    private

    def deep_copy(value)
      case value
      when Hash
        value.transform_values { |entry| deep_copy(entry) }
      when Array
        value.map { |entry| deep_copy(entry) }
      else
        value
      end
    end
  end
end
