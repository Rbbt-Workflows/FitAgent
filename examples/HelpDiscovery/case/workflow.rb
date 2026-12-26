require 'scout-ai'
require 'scout/workflow/live'

module Labels
  extend Workflow

  desc 'Format a sample number as a legacy identifier.'
  input :number, :integer, 'Sample number', nil, required: true
  task :sample_id => :string do |number|
    "S#{number}"
  end
  export :sample_id
  extend LiveWorkflow
end
