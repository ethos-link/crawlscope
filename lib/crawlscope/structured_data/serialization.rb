# frozen_string_literal: true

require "json"

module Crawlscope
  module StructuredData
    module Serialization
      ESCAPES = {"<" => "\\u003c", ">" => "\\u003e", "&" => "\\u0026", "\u2028" => "\\u2028", "\u2029" => "\\u2029"}.freeze

      def self.json(data)
        JSON.generate(data).gsub(/[<>&\u2028\u2029]/, ESCAPES)
      end
    end
  end
end
