# frozen_string_literal: true

require_relative '../../lib/generators/menu_generator'
require_relative '../../lib/utilities/desktop_downloader'

# The questions of `raider new`, answered by a stand-in prompt. Nothing is generated or installed
RSpec.describe MenuGenerator do # rubocop:disable RSpec/FilePath
  # Answers each question with the choice of that name, and notes what was asked
  let(:prompt_class) do
    Class.new do
      attr_reader :asked, :said
      attr_accessor :answers, :download

      def initialize
        @asked = []
        @said = []
      end

      def select(question)
        @asked << question
        choices = {}
        yield(Struct.new(:choices) { def choice(name, action) = choices[name.to_s] = action }.new(choices))
        choices.fetch(answers.shift).call
      end

      def yes?(question)
        @asked << question
        download
      end

      %i[say ok warn].each { |kind| define_method(kind) { |text| @said << [kind, text] } }
    end
  end
  let(:prompt) { prompt_class.new }
  let(:menu) { described_class.new('shop') }

  before do
    allow(TTY::Prompt).to receive(:new).and_return(prompt)
    allow(menu).to receive(:generate_framework)
    allow(menu).to receive(:system)
    allow(menu).to receive(:puts)
    # Also where the offer is declined, so a menu that ignored the answer would still stay offline
    allow(DesktopDownloader).to receive_messages(latest_version: nil, download: nil)
    prompt.download = false
  end

  def answer(*answers)
    prompt.answers = answers
    menu.generate_choice_menu
  end

  def generated(**expected)
    expect(menu).to have_received(:generate_framework).with(hash_including(name: 'shop', framework: 'rspec', **expected))
  end

  { 'iOS' => 'ios', 'Android' => 'android', 'Cross_Platform' => 'cross_platform' }.each do |choice, automation|
    it "builds an #{automation} project after the platform and examples questions only" do
      answer('Appium', choice, 'Yes')

      generated(automation:, accessibility: false, ci: nil, examples: true)
      expect(prompt.asked[0..2]).to eq(['Please select your automation framework',
                                        'Please select your mobile platform', 'Do you want example tests?'])
    end
  end

  it 'builds a web project with axe, Azure and no examples when asked to, and lists them' do
    answer('Selenium', 'No', 'Yes', 'Azure Pipelines')

    generated(automation: 'selenium', accessibility: true, ci: 'azure', examples: false)
    ['  Accessibility: enabled', '  CI: Azure Pipelines', '  Example tests: none'].each do |line|
      expect(menu).to have_received(:puts).with(line)
    end
  end

  it 'lists what was chosen before building' do
    answer('Selenium', 'Yes', 'No', 'GitHub Actions')

    ['Chosen Options:', '  Automation Type: selenium', '  Framework: rspec'].each do |line|
      expect(menu).to have_received(:puts).with(line)
    end
  end

  it 'lists none of those extras for the defaults' do
    answer('Selenium', 'Yes', 'No', 'GitHub Actions')

    generated(automation: 'selenium', accessibility: false, ci: nil, examples: true)
    expect(menu).not_to have_received(:puts).with(/Accessibility|CI:|Example tests/)
    expect(prompt.said.last).to eq([:say, 'You have chosen to use Rspec with selenium'])
  end

  [
    %w[Quit], %w[Appium Quit], %w[Selenium Quit], %w[Selenium Yes Quit], %w[Selenium Yes No Quit]
  ].each do |answers|
    it "leaves without building anything on #{answers.join(', ')}" do
      expect { answer(*answers) }.to raise_error(SystemExit)
      expect(menu).not_to have_received(:generate_framework)
      expect(menu).not_to have_received(:system)
    end
  end

  describe 'the Raider Desktop offer' do
    before do
      prompt.download = true
      allow(DesktopDownloader).to receive_messages(platform_display_name: 'Plan 9', latest_version: 'v3',
                                                   download: '/tmp/app')
    end

    def build = answer('Appium', 'iOS', 'Yes')

    it 'downloads nothing when declined' do
      prompt.download = false

      build

      expect(DesktopDownloader).not_to have_received(:download)
    end

    it 'downloads and says where the file is' do
      build

      expect(prompt.said).to include([:say, a_string_matching(/Downloading Raider Desktop v+3 for Plan 9/)],
                                     [:ok, 'Downloaded to: /tmp/app'])
    end

    it 'says how to try later when GitHub is out of reach' do
      allow(DesktopDownloader).to receive(:latest_version).and_return(nil)

      build

      expect(DesktopDownloader).not_to have_received(:download)
      expect(prompt.said).to include([:warn, a_string_including('raider u desktop')])
    end

    it 'points to the releases page when there is no file for this computer' do
      allow(DesktopDownloader).to receive(:download).and_return(nil)

      build

      expect(prompt.said).to include([:warn, a_string_including('github.com/RaiderHQ/raider_desktop/releases')])
    end
  end
end
