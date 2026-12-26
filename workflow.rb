require 'scout-ai'

module FitAgent
  extend Workflow
  self.include_workflow AgentWorkflow
end

require_relative 'lib/FitAgent/tasks/use_case'
require_relative 'lib/FitAgent/tasks/evaluation'
require_relative 'lib/FitAgent/tasks/agent_ask'
require_relative 'lib/FitAgent/tasks/trial'
