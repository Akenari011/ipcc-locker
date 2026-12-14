#!/usr/bin/env ruby
# Generates IPCCLocker.xcodeproj with the xcodeproj gem (classic pbxproj format,
# opens in Xcode 15/16/26).

require 'xcodeproj'
require 'fileutils'

root = File.expand_path('..', __dir__)
proj_path = File.join(root, 'IPCCLocker.xcodeproj')
FileUtils.rm_rf(proj_path)

project = Xcodeproj::Project.new(proj_path)

target = project.new_target(:application, 'IPCCLocker', :ios, '17.0')

group = project.main_group.new_group('IPCCLocker', 'IPCCLocker')

source_refs = []
Dir.glob(File.join(root, 'IPCCLocker', '*')).sort.each do |path|
  next if File.directory?(path)
  name = File.basename(path)
  ref = group.new_reference(name)
  if name.end_with?('.swift') || name.end_with?('.m')
    source_refs << ref
  end
end
target.add_file_references(source_refs)

# Drop the default Foundation.framework reference (SDK-version specific path).
# Swift imports auto-link Foundation/SwiftUI/UIKit.
target.frameworks_build_phase.files.clear
project.frameworks_group.children.clear

project.build_configurations.each do |config|
  config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
  config.build_settings['SDKROOT'] = 'iphoneos'
  config.build_settings['SWIFT_VERSION'] = '5.0'
  config.build_settings['CLANG_ENABLE_OBJC_ARC'] = 'YES'
  config.build_settings['CLANG_ENABLE_MODULES'] = 'YES'
  config.build_settings['ENABLE_USER_SCRIPT_SANDBOXING'] = 'NO'
  config.build_settings['DEVELOPMENT_LANGUAGE'] = 'en'
end

target.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.liyansum.ipcclocker',
    'INFOPLIST_FILE' => 'IPCCLocker/Info.plist',
    'SWIFT_OBJC_BRIDGING_HEADER' => 'IPCCLocker/Bridging-Header.h',
    'SWIFT_VERSION' => '5.0',
    'IPHONEOS_DEPLOYMENT_TARGET' => '17.0',
    'TARGETED_DEVICE_FAMILY' => '1',
    'GENERATE_INFOPLIST_FILE' => 'NO',
    'CODE_SIGN_STYLE' => 'Automatic',
    'DEVELOPMENT_TEAM' => '',
    'MARKETING_VERSION' => '1.0',
    'CURRENT_PROJECT_VERSION' => '1',
    'LD_RUNPATH_SEARCH_PATHS' => '$(inherited) @executable_path/Frameworks',
    'CLANG_ENABLE_OBJC_ARC' => 'YES',
    'CLANG_ENABLE_MODULES' => 'YES',
    'ENABLE_USER_SCRIPT_SANDBOXING' => 'NO',
    'SWIFT_OPTIMIZATION_LEVEL' => '-Onone'
  )
  config.build_settings.delete('ASSETCATALOG_COMPILER_APPICON_NAME')
  config.build_settings.delete('ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME')
end
# Release optimization
if (rel = target.build_configurations.find { |c| c.name == 'Release' })
  rel.build_settings['SWIFT_OPTIMIZATION_LEVEL'] = '-O'
end

project.save

scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target)
scheme.set_launch_target(target)
scheme.save_as(proj_path, 'IPCCLocker', true)

# sanity re-open
check = Xcodeproj::Project.open(proj_path)
puts "targets: #{check.targets.map(&:name).join(', ')}"
puts "sources: #{check.targets.first.source_build_phase.files.map { |f| f.file_ref.path }.join(', ')}"
puts "schemes: #{Dir.glob(File.join(proj_path, 'xcshareddata/xcschemes/*')).map { |x| File.basename(x) }.join(', ')}"
