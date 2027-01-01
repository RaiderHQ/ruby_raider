# frozen_string_literal: true

require 'thor'
require_relative '../../lib/commands/utility_commands'
require_relative '../../lib/utilities/desktop_downloader'
require_relative '../../lib/ruby_raider/ffmpeg'

# Each command alone: the settings writer, the downloader and ffmpeg are stand-ins
RSpec.describe UtilityCommands do
  def raider(*args) = described_class.start(args.map(&:to_s))

  describe 'settings' do
    {
      %w[path pages] => [:page_path=, 'pages'],
      %w[path helpers --helper] => [:helper_path=, 'helpers'],
      %w[path specs --spec] => [:spec_path=, 'specs'],
      %w[path specs -s] => [:spec_path=, 'specs'],
      %w[url http://shop.test/] => [:url=, 'http://shop.test/'],
      %w[viewport 800x600] => [:viewport=, '800x600'],
      %w[platform ios] => [:platform=, 'ios']
    }.each do |args, (setting, value)|
      it "`#{args.join(' ')}` sets #{setting} #{value}" do
        allow(Utilities).to receive(setting)

        raider(*args)

        expect(Utilities).to have_received(setting).with(value)
      end
    end

    { 'headless' => [:headless=, 'Headless mode'], 'strict' => [:strict=, 'Strict mode'],
      'actionability' => [:actionability=, 'Actionability'] }.each do |command, (setting, label)|
      { 'on' => true, 'ON' => true, 'true' => true, '1' => true, 'yes' => true, 'off' => false, 'no' => false }.each do |word, enabled|
        it "`#{command} #{word}` turns it #{enabled ? 'on' : 'off'} and says so" do
          allow(Utilities).to receive(setting)

          expect { raider(command, word) }.to output(/#{label} #{enabled ? 'enabled' : 'disabled'}/).to_stdout
          expect(Utilities).to have_received(setting).with(enabled)
        end
      end
    end
  end

  describe 'browser' do
    before do
      allow(Utilities).to receive(:browser=)
      allow(Utilities).to receive(:browser_options=)
      allow(Utilities).to receive(:delete_browser_options)
    end

    it 'sets only the browser without options' do
      raider(:browser, 'firefox')

      expect(Utilities).to have_received(:browser=).with('firefox')
      expect(Utilities).not_to have_received(:browser_options=)
      expect(Utilities).not_to have_received(:delete_browser_options)
    end

    it 'sets the browser and then its options' do
      raider(:browser, 'firefox', '--opts', 'headless', 'kiosk')

      expect(Utilities).to have_received(:browser=).with('firefox').ordered
      expect(Utilities).to have_received(:browser_options=).with([%w[headless kiosk]]).ordered
    end

    it 'deletes the options without changing the browser' do
      raider(:browser, '--delete')

      expect(Utilities).not_to have_received(:browser=)
      expect(Utilities).to have_received(:delete_browser_options)
    end

    it 'sets options with browser_options, and leaves the old ones alone' do
      raider(:browser_options, 'headless', 'kiosk')

      expect(Utilities).to have_received(:browser_options=).with(%w[headless kiosk])
      expect(Utilities).not_to have_received(:delete_browser_options)
    end

    it 'deletes options with browser_options --delete and writes none' do
      raider(:browser_options, '--delete')

      expect(Utilities).to have_received(:delete_browser_options)
      expect(Utilities).not_to have_received(:browser_options=)
    end
  end

  describe 'running' do
    before do
      allow(Utilities).to receive(:run)
      allow(Utilities).to receive(:parallel_run)
    end

    it 'runs the tests one after another by default' do
      raider(:raid)

      expect(Utilities).to have_received(:run).with(nil)
      expect(Utilities).not_to have_received(:parallel_run)
    end

    it 'runs them in parallel with --parallel' do
      raider(:raid, '--parallel')

      expect(Utilities).to have_received(:parallel_run).with(nil)
      expect(Utilities).not_to have_received(:run)
    end

    it 'hands the options of --opts to either runner' do
      raider(:raid, '--opts', 'fail-fast')
      raider(:raid, '--parallel', '--opts', 'fail-fast')

      expect(Utilities).to have_received(:run).with(['fail-fast'])
      expect(Utilities).to have_received(:parallel_run).with(['fail-fast'])
    end

    it 'starts appium' do
      command = described_class.new
      allow(command).to receive(:system)

      command.start_appium

      expect(command).to have_received(:system).with('appium')
    end
  end

  describe 'video' do
    before { allow(Utilities).to receive(:video_enabled=) }

    it 'turns recording on and off' do
      expect { raider(:video, 'on') }.to output(/Failure video enabled/).to_stdout
      expect { raider(:video, 'off') }.to output(/Failure video disabled/).to_stdout
      expect(Utilities).to have_received(:video_enabled=).with(true).ordered
      expect(Utilities).to have_received(:video_enabled=).with(false).ordered
    end

    it 'prints where ffmpeg was installed' do
      allow(RubyRaider::Ffmpeg).to receive(:ensure!).and_return('/opt/tools/ffmpeg')

      expect { raider(:video, 'install') }.to output("/opt/tools/ffmpeg\n").to_stdout
    end

    it 'exits 1 when ffmpeg could not be installed' do
      allow(RubyRaider::Ffmpeg).to receive(:ensure!).and_return(nil)

      expect { raider(:video, 'install') }.to raise_error(SystemExit) { |exit| expect(exit.status).to eq(1) }
    end

    it 'says which version is installed' do
      allow(RubyRaider::Ffmpeg).to receive(:resolve).and_return('/opt/tools/ffmpeg')

      expect { raider(:video, 'status') }
        .to output("ffmpeg #{RubyRaider::Ffmpeg::MANIFEST[:version]}: /opt/tools/ffmpeg\n").to_stdout
    end

    it 'says that an ffmpeg named by RAIDER_FFMPEG_PATH is used' do
      allow(RubyRaider::Ffmpeg).to receive(:resolve).and_return('/my/ffmpeg')
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('RAIDER_FFMPEG_PATH').and_return('/my/ffmpeg')

      expect { raider(:video, 'status') }.to output("ffmpeg (RAIDER_FFMPEG_PATH): /my/ffmpeg\n").to_stdout
    end

    it 'says when ffmpeg is not installed' do
      allow(RubyRaider::Ffmpeg).to receive(:resolve).and_return(nil)

      expect { raider(:video, 'status') }.to output(/: not installed$/).to_stdout
    end

    it 'exits 1 on an unknown action and changes nothing' do
      expect { raider(:video, 'maybe') }
        .to raise_error(SystemExit) { |exit| expect(exit.status).to eq(1) }
        .and output("Unknown video command 'maybe'. Use install|status|on|off\n").to_stderr
      expect(Utilities).not_to have_received(:video_enabled=)
    end
  end

  describe 'trace' do
    before { allow(Utilities).to receive(:trace_enabled=) }

    it 'turns capture on and off' do
      expect { raider(:trace, 'on') }.to output(/Trace capture enabled/).to_stdout
      expect { raider(:trace, 'off') }.to output(/Trace capture disabled/).to_stdout
      expect(Utilities).to have_received(:trace_enabled=).with(true).ordered
      expect(Utilities).to have_received(:trace_enabled=).with(false).ordered
    end

    it 'exits 1 on an unknown action and changes nothing' do
      expect { raider(:trace, 'maybe') }
        .to raise_error(SystemExit) { |exit| expect(exit.status).to eq(1) }
        .and output("Unknown trace command 'maybe'. Use on|off\n").to_stderr
      expect(Utilities).not_to have_received(:trace_enabled=)
    end
  end

  describe 'desktop' do
    before do
      allow(DesktopDownloader).to receive(:download).and_return('somewhere/Raider.dmg')
      allow(DesktopDownloader).to receive(:platform_display_name).and_return('Plan 9')
    end

    it 'names the version and downloads into the folder asked for' do
      allow(DesktopDownloader).to receive(:latest_version).and_return('v1.2.3')

      expect { raider(:desktop, '--path', 'somewhere') }
        .to output(/Raider Desktop vv?1\.2\.3 available for Plan 9.*downloaded successfully/m).to_stdout
      expect(DesktopDownloader).to have_received(:download).with('somewhere')
    end

    it 'says GitHub is out of reach and downloads nothing' do
      allow(DesktopDownloader).to receive(:latest_version).and_return(nil)

      expect { raider(:desktop) }.to output(/Could not reach GitHub releases/).to_stdout
      expect(DesktopDownloader).not_to have_received(:download)
    end
  end
end

# What comes before the commands. The stub that cleans up 4.1 schedules is a stand-in: it reaches the scheduler
RSpec.describe 'raider before its commands' do
  def exit_status
    yield
  rescue SystemExit => e
    e.status
  end

  before do
    require_relative '../../lib/ruby_raider'
    require_relative '../../lib/utilities/schedules/legacy_stub'
  end

  %w[flow f].each do |name|
    it "hands `#{name} run` of a 4.1 schedule to the stub and exits with its code" do
      allow(RubyRaider::Schedules::LegacyStub).to receive(:run).and_return(2)

      expect(exit_status { RubyRaider::Raider.start([name, 'run', 'x']) }).to eq(2)
      expect(RubyRaider::Schedules::LegacyStub).to have_received(:run).with(%w[run x])
    end
  end

  it 'exits 2 when the stub itself fails' do
    allow(RubyRaider::Schedules::LegacyStub).to receive(:run).and_raise(LoadError)

    expect(exit_status { RubyRaider::Raider.start(%w[flow run]) }).to eq(2)
  end

  %w[schedule sc].each do |name|
    it "refuses a `#{name}` argument that is not UTF-8, naming it" do
      bad = "caf\xE9".dup.force_encoding('UTF-8')

      expect { expect(exit_status { RubyRaider::Raider.start([name, 'add', bad]) }).to eq(2) }
        .to output(/Invalid argument .*use valid UTF-8/).to_stderr
    end
  end
end
