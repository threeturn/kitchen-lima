# frozen_string_literal: true

require "spec_helper"
require "tempfile"

RSpec.describe Kitchen::Driver::Lima do
  let(:logged_output) { StringIO.new }
  let(:logger) { Logger.new(logged_output) }
  let(:platform) { double("platform", name: "freebsd-15.1") }
  let(:suite) { double("suite", name: "default") }
  let(:instance) { double("instance", name: "default-freebsd-151", platform: platform, suite: suite, logger: logger) }
  let(:kitchen_root) { "/projects/cookbook-a" }
  let(:vm_name) { "tk-default-freebsd-151-#{Digest::SHA256.hexdigest(kitchen_root)[0, 8]}" }
  let(:config) { { kitchen_root: kitchen_root, template: "freebsd-15.1" } }
  let(:state) { {} }

  subject(:driver) { described_class.new(config).finalize_config!(instance) }

  describe "#resolve_template" do
    it "resolves freebsd-15.1 alias to template:freebsd-15" do
      expect(driver.send(:resolve_template, "freebsd-15.1")).to eq("template:freebsd-15")
    end

    it "resolves freebsd-15.2 alias to template:freebsd-15" do
      expect(driver.send(:resolve_template, "freebsd-15.2")).to eq("template:freebsd-15")
    end

    it "resolves alma10 alias to template:almalinux-10" do
      expect(driver.send(:resolve_template, "alma10")).to eq("template:almalinux-10")
    end

    it "resolves almalinux-10.3 aliases to template:almalinux-10" do
      expect(driver.send(:resolve_template, "almalinux-10.3")).to eq("template:almalinux-10")
      expect(driver.send(:resolve_template, "almalinux10.3")).to eq("template:almalinux-10")
    end

    it "resolves alma9 alias to template:almalinux-9" do
      expect(driver.send(:resolve_template, "alma9")).to eq("template:almalinux-9")
    end

    it "preserves explicit template: prefix" do
      expect(driver.send(:resolve_template, "template:custom")).to eq("template:custom")
    end

    it "preserves https URLs" do
      url = "https://example.com/lima-template.yaml"
      expect(driver.send(:resolve_template, url)).to eq(url)
    end

    it "resolves existing local file path to absolute path" do
      Tempfile.create(["lima", ".yaml"]) do |f|
        expect(driver.send(:resolve_template, f.path)).to eq(File.expand_path(f.path))
      end
    end
  end

  describe "#default_vm_name" do
    it "is stable for a project and differs between projects" do
      other = described_class.new(config.merge(kitchen_root: "/projects/cookbook-b")).finalize_config!(instance)

      expect(driver.send(:default_vm_name)).to eq(vm_name)
      expect(other.send(:default_vm_name)).not_to eq(vm_name)
    end
  end

  describe "#create" do
    let(:executed_commands) { [] }
    let(:ssh_config_content) do
      <<~SSH
        HostName 127.0.0.1
        Port 54321
        User testuser
        IdentityFile "/path/to/key"
      SSH
    end

    before do
      allow(driver).to receive(:run_cmd) { |cmd| executed_commands << cmd; true }
      allow(File).to receive(:exist?).and_call_original
      allow(File).to receive(:exist?).with(%r{\.lima/#{vm_name}/ssh\.config}).and_return(true)
      allow(File).to receive(:read).and_call_original
      allow(File).to receive(:read).with(%r{\.lima/#{vm_name}/ssh\.config}).and_return(ssh_config_content)
    end

    it "builds the basic limactl start command" do
      driver.create(state)
      cmd = executed_commands.first
      expect(cmd).to include("limactl", "start", "--name=#{vm_name}", "--vm-type=qemu")
      expect(cmd).to include("--cpus=2", "--memory=2", "--tty=false", "template:freebsd-15")
      expect(state[:hostname]).to eq("127.0.0.1")
      expect(state[:port]).to eq(54321)
      expect(state[:username]).to eq("testuser")
      expect(state[:ssh_key]).to eq("/path/to/key")
      expect(state[:lima_instance]).to eq(vm_name)
    end

    context "with explicit set expressions" do
      let(:config) do
        {
          kitchen_root: kitchen_root,
          template: "freebsd-15.1",
          set: [
            ".upgradePackages = false",
            '.provision += [{"mode": "boot", "script": "echo hello"}]'
          ]
        }
      end

      it "appends each --set argument" do
        driver.create(state)
        cmd = executed_commands.first
        expect(cmd).to include("--set=.upgradePackages = false")
        expect(cmd).to include('--set=.provision += [{"mode": "boot", "script": "echo hello"}]')
      end
    end

    context "with structured lima_config" do
      let(:config) do
        {
          kitchen_root: kitchen_root,
          template: "freebsd-15.1",
          lima_config: {
            upgradePackages: false,
            mountInotify: true,
            guestInstallPrefix: "/opt/local"
          }
        }
      end

      it "formats and appends --set arguments" do
        driver.create(state)
        cmd = executed_commands.first
        expect(cmd).to include("--set=.upgradePackages = false")
        expect(cmd).to include("--set=.mountInotify = true")
        expect(cmd).to include('--set=.guestInstallPrefix = "/opt/local"')
      end
    end

    it "properly escapes strings with quotes, backslashes, and newlines" do
      expect(driver.send(:format_yaml_scalar, "a \"b\" \\ c\nd")).to eq('"a \\"b\\" \\\\ c\\nd"')
    end

    it "respects LIMA_HOME when locating ssh.config" do
      custom_home = "/tmp/custom-lima-home"
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("LIMA_HOME").and_return(custom_home)
      allow(File).to receive(:exist?).with("#{custom_home}/#{vm_name}/ssh.config").and_return(true)
      allow(File).to receive(:read).with("#{custom_home}/#{vm_name}/ssh.config").and_return(ssh_config_content)

      driver.create(state)
      expect(state[:port]).to eq(54321)
      expect(state[:lima_instance]).to eq(vm_name)
    end

    it "preserves state[:lima_instance] and logs serial.log tail when create fails" do
      allow(driver).to receive(:run_cmd).and_raise(Kitchen::ActionFailed, "boom")
      allow(File).to receive(:exist?).with(%r{\.lima/#{vm_name}/serial\.log}).and_return(true)
      allow(File).to receive(:readlines).with(%r{\.lima/#{vm_name}/serial\.log}, chomp: true).and_return(["boot line 1", "panic: test"])

      expect { driver.create(state) }.to raise_error(Kitchen::ActionFailed, "boom")
      expect(state[:lima_instance]).to eq(vm_name)
      expect(logged_output.string).to include("panic: test")
    end
  end

  describe "#create after an earlier create" do
    it "does nothing when the VM was fully created" do
      state.merge!(lima_instance: vm_name, hostname: "127.0.0.1")
      expect(driver).not_to receive(:run_cmd)
      expect(driver).not_to receive(:system)
      driver.create(state)
    end

    it "removes the partial VM and starts again when the earlier create failed" do
      state[:lima_instance] = vm_name
      expect(driver).to receive(:system)
        .with("limactl", "delete", "--force", vm_name, out: File::NULL, err: File::NULL).ordered.and_return(true)
      expect(driver).to receive(:run_cmd).ordered.and_raise(Kitchen::ActionFailed, "boom again")

      expect { driver.create(state) }.to raise_error(Kitchen::ActionFailed, "boom again")
    end
  end

  describe "#destroy" do
    it "does not delete anything without recorded state" do
      expect(driver).not_to receive(:system)
      driver.destroy(state)
    end

    it "calls limactl delete with force" do
      state[:lima_instance] = "tk-test-vm"
      expect(driver).to receive(:system).with("limactl", "delete", "--force", "tk-test-vm", out: File::NULL, err: File::NULL).and_return(true)
      driver.destroy(state)
      expect(state).to be_empty
    end
  end
end
