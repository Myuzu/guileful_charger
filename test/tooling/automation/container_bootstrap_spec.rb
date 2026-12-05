# typed: false

# rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
require "spec_helper"
require "fileutils"
require "open3"
require "tmpdir"

RSpec.describe "Container bootstrap" do # rubocop:disable RSpec/DescribeClass
  let(:root) { File.expand_path("../../..", __dir__) }
  let(:directory) { Dir.mktmpdir("rails-bootstrap") }
  let(:commands) { File.readlines(File.join(directory, "calls"), chomp: true) }
  let(:probe) { "exec -T rails-app ruby -e print RUBY_VERSION" }

  around do |example|
    %w[Makefile script].each { |entry| File.symlink(File.join(root, entry), File.join(directory, entry)) }
    stub = File.join(directory, "docker-compose")
    File.write(stub, <<~'SH')
      #!/bin/sh
      set -eu
      shift 2
      printf '%s\n' "$*" >> calls
      case "$*" in
        "up -d"|"exec rails-app bundle install") ;;
        "exec rails-app bin/rails db:prepare RAILS_ENV=test"|"exec rails-app bin/rspec") ;;
        "exec -T rails-app bundle exec ruby bin/test_tooling automation"|"exec -T -e CI=1 rails-app bundle exec ruby bin/test_tooling compiler") ;;
        "exec -T rails-app ruby -e print RUBY_VERSION")
          test "$PROBE_STATUS" = 0 || exit "$PROBE_STATUS"
          cat running-ruby
          ;;
        "build --build-arg RUBY_VERSION="*) exit "$BUILD_STATUS" ;;
        "up -d --no-deps --force-recreate rails-app") printf '%s' "$REBUILT_RUBY" > running-ruby ;;
        *) exit 99 ;;
      esac
    SH
    File.chmod(0o755, stub)
    example.run
  ensure
    FileUtils.remove_entry(directory)
  end

  def bootstrap(target: "bootstrap", running: "4.0.9", pinned: "4.0.10", rebuilt: "4.0.10", build_status: "0", probe_status: "0")
    File.write(File.join(directory, ".ruby-version"), "#{pinned}\n")
    File.write(File.join(directory, "running-ruby"), running)
    env = {
      "PATH" => "#{directory}:/usr/bin:/bin",
      "MAKEFLAGS" => nil,
      "BUILD_STATUS" => build_status,
      "PROBE_STATUS" => probe_status,
      "REBUILT_RUBY" => rebuilt
    }

    Open3.capture3(env, "make", "-j2", target, chdir: directory)
  end

  it "installs gems directly when the running Ruby matches the pin" do
    _stdout, stderr, status = bootstrap(running: "4.0.10")

    expect(status).to be_success, stderr
    expect(commands).to eq([ "up -d", probe, "exec rails-app bundle install" ])
  end

  it "builds and recreates only Rails with the pinned Ruby before installing gems" do
    _stdout, stderr, status = bootstrap(pinned: "4.0.11", rebuilt: "4.0.11")

    expect(status).to be_success, stderr
    expect(commands).to eq([
      "up -d", probe, "build --build-arg RUBY_VERSION=4.0.11 rails-app",
      "up -d --no-deps --force-recreate rails-app", probe, "exec rails-app bundle install"
    ])
  end

  it "bootstraps the Compose Rails image before running the full suites" do
    _stdout, stderr, status = bootstrap(target: "test-all")

    expect(status).to be_success, stderr
    expect(commands.first(6)).to eq([
      "up -d", probe, "build --build-arg RUBY_VERSION=4.0.10 rails-app",
      "up -d --no-deps --force-recreate rails-app", probe, "exec rails-app bundle install"
    ])
    expect(commands).to include("exec rails-app bin/rspec",
                                "exec -T rails-app bundle exec ruby bin/test_tooling automation",
                                "exec -T -e CI=1 rails-app bundle exec ruby bin/test_tooling compiler")
    expect(commands.index("exec rails-app bin/rails db:prepare RAILS_ENV=test")).to be < commands.index("exec rails-app bin/rspec")
  end

  it "stops before replacing the container or installing gems when the build fails" do
    _stdout, _stderr, status = bootstrap(build_status: "42")

    expect(status).not_to be_success
    expect(commands).to eq([ "up -d", probe, "build --build-arg RUBY_VERSION=4.0.10 rails-app" ])
  end

  it "stops before installing gems if the replacement still uses the wrong Ruby" do
    _stdout, stderr, status = bootstrap(rebuilt: "4.0.9")

    expect(status).not_to be_success
    expect(stderr).to include("rails-app is running Ruby 4.0.9, expected 4.0.10")
    expect(commands.last).to eq(probe)
    expect(commands).not_to include("exec rails-app bundle install")
  end

  it "stops when the running Ruby cannot be inspected" do
    _stdout, _stderr, status = bootstrap(probe_status: "43")

    expect(status).not_to be_success
    expect(commands).to eq([ "up -d", probe ])
  end

  it "requires a nonempty Ruby version pin" do
    _stdout, stderr, status = bootstrap(pinned: "")

    expect(status).not_to be_success
    expect(stderr).to include(".ruby-version must specify a Ruby version")
    expect(commands).to eq([ "up -d" ])
  end
end
