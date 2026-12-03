# frozen_string_literal: true

require "date"
require "time"

module Crawlscope
  module StructuredData
    module Properties
      CONTEXT = "https://schema.org"

      def self.normalize(value)
        case value
        when Hash then normalize_hash(value)
        when Array then value.map { |entry| normalize(entry) }
        when Date, Time then value.iso8601
        when String then value.dup
        else value
        end
      end

      def self.name(key)
        return key if key.is_a?(String)
        return "@id" if key == :id

        text = key.to_s
        return text unless text.include?("_")

        first, *rest = text.split("_")
        first + rest.map(&:capitalize).join
      end

      def self.normalize_hash(value)
        value.each_with_object({}) do |(key, entry), result|
          next if entry.nil? || (key == "@context" && entry == CONTEXT)

          result[name(key)] = normalize(entry)
        end
      end
      private_class_method :normalize_hash
    end
  end
end
