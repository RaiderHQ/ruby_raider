# frozen_string_literal: true

require 'thor'
require 'yaml'
require 'pathname'
require_relative 'name_normalizer'
require_relative 'project_detector'

class Scaffolding < Thor::Group
  include Thor::Actions

  argument :name, optional: true
  argument :path, optional: true

  def self.source_root
    "#{File.dirname(__FILE__)}/templates"
  end

  # --- Generation methods ---

  def generate_page
    write_template('page_object.tt', default_path("page_objects/pages/#{normalized_name}.rb", '_page.rb'))
  end

  def generate_spec
    write_template('spec.tt', default_path("spec/#{normalized_name}_page_spec.rb", '_spec.rb'))
  end

  def generate_helper
    write_template('helper.tt', default_path("helpers/#{normalized_name}_helper.rb", '_helper.rb'))
  end

  def generate_component
    write_template('component.tt', default_path("page_objects/components/#{normalized_name}.rb", '.rb'))
  end

  def generate_config
    template('../../generators/templates/common/config.tt',
             default_path('config/config.yml', '.yml'))
  end

  # --- Template helpers (available in .tt files) ---

  def class_name
    NameNormalizer.to_class_name(name)
  end

  def page_class_name
    NameNormalizer.to_page_class(name)
  end

  def normalized_name
    NameNormalizer.normalize(name)
  end

  def nested?
    NameNormalizer.nested?(name)
  end

  def module_parts
    NameNormalizer.module_parts(name)
  end

  def leaf_name
    NameNormalizer.leaf_name(name)
  end

  def automation_type
    ScaffoldProjectDetector.detect_automation
  end

  def project_config
    ScaffoldProjectDetector.config
  end

  def selenium?
    automation_type == 'selenium'
  end

  def default_path(standard_path, file_type)
    path ? "#{path}/#{normalized_name}#{file_type}" : standard_path
  end

  # require_relative argument from the file being generated to the project's abstract
  # page or component. Falls back to the conventional '../abstract/<kind>' when the
  # project has no page_objects/abstract/<kind>.rb to point at.
  def abstract_require(kind)
    project_file = "page_objects/abstract/#{kind}"
    return "../abstract/#{kind}" unless File.file?(File.join(project_root, "#{project_file}.rb"))

    relative_require(project_file) || "../abstract/#{kind}"
  end

  # require_relative argument from the spec being generated to the page that
  # `raider g page NAME` writes (honouring page_path in config/config.yml).
  def page_require
    page_path = project_config['page_path']
    page_file = page_path ? "#{page_path}/#{normalized_name}_page" : "page_objects/pages/#{normalized_name}"
    relative_require(page_file) || "../page_objects/pages/#{normalized_name}"
  end

  private

  attr_accessor :output_file

  def write_template(source, destination)
    self.output_file = destination
    template(source, destination)
  end

  def project_root
    File.expand_path(destination_root)
  end

  def relative_require(project_file)
    target = real_path(File.expand_path(project_file, project_root))
    from = real_path(File.dirname(File.expand_path(output_file, project_root)))
    target.relative_path_from(from).to_s
  rescue ArgumentError, SystemCallError
    nil
  end

  # Resolves links in the part of the path that exists, so /tmp and /private/tmp
  # (or any symlinked folder) give the same relative path require_relative sees.
  def real_path(path)
    existing = Pathname.new(path)
    existing = existing.parent until existing.exist? || existing.root?
    existing.realpath.join(Pathname.new(path).relative_path_from(existing))
  end
end
