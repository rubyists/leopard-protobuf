# frozen_string_literal: true

source 'https://rubygems.org'

local_leopard = File.expand_path('../..', __dir__)
if ENV['LEOPARD_LOCAL'] != '0' && File.exist?(File.join(local_leopard, 'leopard.gemspec'))
  gem 'leopard', path: local_leopard
elsif ENV['LEOPARD_GIT_BRANCH']
  gem 'leopard', github: 'rubyists/leopard', branch: ENV['LEOPARD_GIT_BRANCH']
end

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
