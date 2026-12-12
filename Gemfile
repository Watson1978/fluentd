source 'https://rubygems.org/'

gemspec

gem 'benchmark'

# Temporary for card 612: use the win32-service that fluent-package bundles.
gem 'win32-service', github: 'fluent-plugins-nursery/win32-service', branch: 'fluent-package', platforms: [:mingw, :x64_mingw]

local_gemfile = File.join(File.dirname(__FILE__), "Gemfile.local")
if File.exist?(local_gemfile)
  puts "Loading Gemfile.local ..." if $DEBUG # `ruby -d` or `bundle -v`
  instance_eval File.read(local_gemfile)
end
