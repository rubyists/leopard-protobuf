# frozen_string_literal: true

require 'rake'
require 'minitest/test_task'
require 'bundler/gem_tasks'
require 'rubocop/rake_task'
require 'open3'
require 'yard'
require 'yard/rake/yardoc_task'

RuboCop::RakeTask.new
YARD::Rake::YardocTask.new(:yard)

Minitest::TestTask.create(:test) do |task|
  task.libs << 'lib'
  task.libs << 'test'
  task.test_globs = ['test/*/**/*.rb']
  task.warning = true
end

# Verifies 100% YARD documentation coverage across lib/.
#
# @return [void]
def verify_yard_coverage!
  output, status = Open3.capture2e('bundle', 'exec', 'yard', 'stats', '--list-undoc')
  puts output
  raise 'yard stats failed' unless status.success?
  return if output.include?('100.00% documented')

  raise 'YARD documentation coverage is incomplete'
end

namespace :yard do
  desc 'Fail if YARD reports incomplete documentation coverage'
  task :verify do
    verify_yard_coverage!
  end
end

task default: %i[rubocop yard:verify test]
