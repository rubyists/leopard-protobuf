# frozen_string_literal: true

source 'https://rubygems.org'

local_leopard = File.expand_path('../..', __dir__)
gem 'leopard', path: local_leopard if ENV['LEOPARD_LOCAL'] != '0' && File.exist?(File.join(local_leopard, 'leopard.gemspec'))

gemspec

group :development, :test do
  gem 'minitest', '~> 5.25'
  gem 'rake', '~> 13.0'
  gem 'rubocop', '~> 1.75'
  gem 'rubocop-minitest', '~> 0.37'
  gem 'rubocop-performance', '~> 1.24'
  gem 'rubocop-rake', '~> 0.7'
  gem 'yard', '~> 0.9'
end
