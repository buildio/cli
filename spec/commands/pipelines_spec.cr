require "../spec_helper"
require "athena-console"
require "athena-console/spec"
require "netrc"
require "../../src/utils"

module Build
  def self.api_host
    "app.build.io"
  end

  def self.api_host_scheme
    "https"
  end
end

require "../../src/commands/base"
require "../../src/commands/app"
require "../../src/commands/pipelines"

class FakePipelinesApi < Build::PipelinesApi
  getter calls = [] of String
  property error : Build::ApiError?

  def create_pipeline(create_pipeline_request : Build::CreatePipelineRequest)
    calls << create_pipeline_request.to_json
    Build::Pipeline.new("p1", create_pipeline_request.name, Build::PipelineTeam.new("t1", "my-team"), nil, nil, nil)
  end

  def add_pipeline_app(pipeline_id_or_name : String, add_pipeline_app_request : Build::AddPipelineAppRequest)
    if e = error
      raise e
    end
    calls << "#{pipeline_id_or_name} #{add_pipeline_app_request.to_json}"
    Build::App.from_json(%({"id":"a1","name":"my-app","team":{},"build_stack":"heroku-24","region":"us-east-1","ssh_host":"h","ssh_port":22}))
  end
end

class FakeAppsApi < Build::AppsApi
  getter calls = [] of String

  def connect_app_github(app_id : String, connect_app_github_request : Build::ConnectAppGithubRequest)
    calls << "#{app_id} #{connect_app_github_request.to_json}"
    nil
  end

  def enable_app_github_auto_deploy(app_id : String, enable_app_github_auto_deploy_request : Build::EnableAppGithubAutoDeployRequest? = nil)
    calls << "#{app_id} #{enable_app_github_auto_deploy_request.to_json}"
    nil
  end
end

class PipelineCreateCommand < Build::Commands::Pipeline::Create
  getter fake = FakePipelinesApi.new

  def pipelines_api : Build::PipelinesApi
    fake
  end
end

class PipelineAddCommand < Build::Commands::Pipeline::Add
  getter fake = FakePipelinesApi.new

  def pipelines_api : Build::PipelinesApi
    fake
  end
end

class GithubConnectCommand < Build::Commands::App::GithubConnect
  getter fake = FakeAppsApi.new

  def apps_api : Build::AppsApi
    fake
  end
end

class GithubAutoDeployCommand < Build::Commands::App::GithubAutoDeploy
  getter fake = FakeAppsApi.new

  def apps_api : Build::AppsApi
    fake
  end
end

private def run(command, input)
  tester = ACON::Spec::CommandTester.new(command)
  tester.execute(input)
  {tester.status, tester.display.gsub(/\e\[[0-9;]*m/, "")}
end

describe "pipeline and GitHub commands" do
  it "creates a pipeline in a team" do
    command = PipelineCreateCommand.new
    status, display = run(command, {"name" => "my-pipe", "--team" => "my-team"})

    status.should eq(ACON::Command::Status::SUCCESS)
    command.fake.calls.should eq([%({"name":"my-pipe","team":"my-team"})])
    display.should contain("Created pipeline my-pipe in my-team")
  end

  it "adds an app to a pipeline stage" do
    command = PipelineAddCommand.new
    status, display = run(command, {"pipeline" => "my-pipe", "--app" => "my-app", "--stage" => "staging"})

    status.should eq(ACON::Command::Status::SUCCESS)
    command.fake.calls.should eq([%(my-pipe {"app":"my-app","stage":"staging"})])
    display.should contain("Added my-app to my-pipe as staging")
  end

  it "prints only the message of an API refusal" do
    command = PipelineAddCommand.new
    command.fake.error = Build::ApiError.new(code: 422, message: %({"code":"invalid","message":"App is already in a pipeline"}))
    status, display = run(command, {"pipeline" => "my-pipe", "--app" => "my-app", "--stage" => "staging"})

    status.should eq(ACON::Command::Status::FAILURE)
    display.should contain("App is already in a pipeline")
    display.should_not contain(%("code"))
  end

  it "prints the field details of a validation failure" do
    command = PipelineAddCommand.new
    command.fake.error = Build::ApiError.new(code: 422, message: %({"code":"validation_failed","message":"Validation failed","details":{"pipeline_stage":["is not included in the list"]}}))
    _, display = run(command, {"pipeline" => "my-pipe", "--app" => "my-app", "--stage" => "bogus"})

    display.should contain("Validation failed: pipeline_stage is not included in the list")
  end

  it "connects an app to a GitHub repo" do
    command = GithubConnectCommand.new
    status, display = run(command, {"repo" => "octo/thing", "--app" => "my-app"})

    status.should eq(ACON::Command::Status::SUCCESS)
    command.fake.calls.should eq([%(my-app {"repo":"octo/thing"})])
    display.should contain("Connected my-app to octo/thing")
  end

  it "leaves the auto deploy branch to the server when -b is not given" do
    command = GithubAutoDeployCommand.new
    status, display = run(command, {"--app" => "my-app"})

    status.should eq(ACON::Command::Status::SUCCESS)
    command.fake.calls.should eq([%(my-app {})])
    display.should contain("Enabled auto deploy for my-app on the repo default branch")
  end
end
