# Run the complete task suite from any working directory.
Dir.chdir(File.expand_path('..', __dir__))
files = Dir[File.join(__dir__, 'FitAgent', 'tasks', 'test_*.rb')].sort
abort 'No FitAgent task tests found' if files.empty?
files.each { |file| require file }
