module FitAgent
  input :agent, :string, "Agent name to resolve in Scout. Omit for the default model", nil
  input :doctrine, :text, "Additional system instructions for this response probe", nil
  chat_task :agent_ask do
    agent_name, doctrine = self.recursive_inputs.values_at :agent, :doctrine
    agent = self.agent agent_name, return_tool_calls: true
    agent.start_chat.follow({role: :system, content: doctrine}) if doctrine
    agent.follow self.chat.reject{|m| %w(agent system tool).include? m[:role].to_s }
    agent
  end

  dep :agent_ask
  input :rubric, :file, 'Path to the rubric file attached to the evaluator chat', nil, required: true
  chat_task :evaluate_agent do
    agent = self.agent 'FitAgent'
    agent.workflow = nil
    agent.user "Evaluate the scenario proposed in the following messages\n"
    agent.follow self.chat
    agent.user "The rubric we want to evaluate is below\n"
    agent.file inputs[:rubric]
    agent.user "Below is the agents response\n"
    agent.follow step(:agent_ask).load

    agent.user "Please return your evaluation based on the agent response above.\n"

    agent
  end

  export :agent_ask, :evaluate_agent
end
