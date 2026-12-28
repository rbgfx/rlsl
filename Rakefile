# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"
require "rubocop/rake_task"

Rake::TestTask.new(:test) do |t|
  t.libs << "test"
  t.libs << "lib"
  t.test_files = FileList["test/**/*_test.rb"]
  # The tests wait for the C compiler most of the time. The report of the coverage needs one process.
  t.options = "--parallel=process" unless ENV["COVERAGE"] == "1"
end

task default: :test

RuboCop::RakeTask.new(:lint) do |task|
  task.options = ["--cache", "false", "--only", "Lint,Security", "lib"]
end

task verify: %i[lint test]
