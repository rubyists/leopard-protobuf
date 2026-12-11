# frozen_string_literal: true

require_relative 'lib/leopard/protobuf/version'

Gem::Specification.new do |spec|
  spec.name = 'leopard-protobuf'
  spec.version = Rubyists::Leopard::Protobuf::VERSION
  spec.authors = ['bougyman']
  spec.email = ['bougyman@users.noreply.github.com']

  spec.summary = 'Protobuf server and client middleware for Leopard NATS services.'
  spec.description = 'Rack-style Protobuf codec middleware for Rubyists::Leopard servers and clients, ' \
                     'resolving schemas via Leopard-Protobuf-Class headers and DescriptorPool with subject-map fallback.'
  spec.homepage = 'https://github.com/rubyists/leopard-protobuf'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 3.3.0'

  spec.metadata['allowed_push_host'] = 'https://rubygems.org'
  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = spec.homepage
  spec.metadata['changelog_uri'] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata['rubygems_mfa_required'] = 'true'

  gemspec = File.basename(__FILE__)
  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).reject do |f|
      (f == gemspec) || f.start_with?(*%w[bin/ ci/ test/ .git .github Gemfile])
    end
  end
  spec.require_paths = ['lib']

  spec.add_dependency 'google-protobuf', '~> 4.0'
  spec.add_dependency 'leopard', '>= 0.4.0'
end
