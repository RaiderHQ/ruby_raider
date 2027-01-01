# frozen_string_literal: true

# rubocop:disable RSpec/MultipleExpectations
require 'erb'
require 'fileutils'
require 'tmpdir'
require_relative '../../../lib/generators/helper_generator'
require_relative '../../../lib/ruby_raider/runtime'
require_relative '../../../lib/ruby_raider/runtime/rspec'
require_relative '../support/browser'

# The video helper a Selenium project gets, recording a real browser. ffmpeg is a stand-in that keeps what it got.
RSpec.describe 'Failure videos of a real browser', :browser do
  include Raider::Matchers

  let(:project) { Dir.mktmpdir('raider-video-project') }
  let(:frames) { File.join(project, 'given-to-ffmpeg') }
  let(:ffmpeg) do
    File.join(project, 'ffmpeg').tap do |path|
      File.write(path, <<~SH)
        #!/bin/sh
        while [ $# -gt 1 ]; do
          if [ "$1" = "-i" ]; then cp -R "$(dirname "$2")" '#{frames}'; fi
          shift
        done
        printf 'webm' > "$1"
      SH
      File.chmod(0o755, path)
    end
  end
  let(:driver) do
    Selenium::WebDriver.for(:chrome, options: Raider::Spec::Browser.options, listener: VideoHelper.listener)
  end
  let(:recorder) { VideoHelper.recorder_for(driver) }

  around do |example|
    previous = ENV.to_h.slice('RAIDER_FFMPEG_PATH', 'VIDEO')
    ENV.delete('VIDEO')
    ENV['RAIDER_FFMPEG_PATH'] = ffmpeg
    Dir.chdir(project) { example.run }
  ensure
    ENV.delete('RAIDER_FFMPEG_PATH')
    ENV.update(previous)
    Object.send(:remove_const, :VideoHelper) if defined?(VideoHelper)
    FileUtils.rm_rf(project)
  end

  before do
    Raider.reset
    template = File.expand_path('../../../lib/generators/templates/helpers/video_helper.tt', __dir__)
    generator = HelpersGenerator.new(%w[selenium rspec proj])
    File.write('video_helper.rb', ERB.new(File.read(template), trim_mode: '-').result(generator.instance_eval { binding }))
    load File.join(project, 'video_helper.rb')
    recorder.start
  end

  after do
    recorder.cleanup
    driver.quit
    Raider.reset
  end

  def test_steps
    driver.navigate.to(Raider::Spec::Browser.fixture_url('checks.html'))
    driver.find_element(id: 'save').click
    driver.find_element(id: 'name').send_keys(' Lee')
  end

  it 'keeps a video of the pages a failed test saw, one frame per step and a last one' do
    test_steps
    expect { expect(driver.find_element(id: 'heading')).to have_text('Refunded', wait: 0.2) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /last seen "Order received"/)
    video = recorder.stop(keep: true)

    expect(File.read(video)).to eq('webm')
    pictures = Dir[File.join(frames, 'frame-*.png')]
    expect(pictures.size).to eq(4)
    expect(pictures.map { |picture| File.binread(picture, 4) }.uniq).to eq(["\x89PNG".b])
    expect(File.read(File.join(frames, 'list.txt')).scan(/^duration /).size).to eq(4)
  end

  it 'keeps nothing of a test that passed' do
    test_steps
    folder = recorder.dir
    expect(recorder.stop(keep: false)).to be_nil
    expect(File.exist?(folder)).to be(false)
    expect(File.exist?(frames)).to be(false)
  end
end
# rubocop:enable RSpec/MultipleExpectations
