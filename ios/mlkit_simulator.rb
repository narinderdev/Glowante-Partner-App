# Lets the app run in Apple silicon simulators (iOS 26 and later run arm64 only).
#
# Google ships ML Kit with arm64 code for real iPhones and x86_64 code for
# simulators. The arm64 code also runs in a simulator once it is labelled for
# one, so `pod install` makes a relabelled copy in Pods/MLKitSimulator and only
# simulator builds use it. Device and App Store builds keep Google's originals.
require 'fileutils'

module MLKitSimulator
  PODS = %w[MLImage MLKitCommon MLKitFaceDetection MLKitVision].freeze
  OUTPUT_DIR = 'MLKitSimulator'.freeze
  ROOT_SETTING = 'MLKIT_FRAMEWORKS_ROOT'.freeze

  MACHO_64_MAGIC = 0xfeedfacf
  LC_BUILD_VERSION = 0x32
  PLATFORM_IOS = 2
  PLATFORM_IOS_SIMULATOR = 7

  module_function

  def prepare(pods_root)
    output_root = File.join(pods_root, OUTPUT_DIR)
    FileUtils.rm_rf(output_root)

    PODS.each do |name|
      source = File.join(pods_root, name, 'Frameworks', "#{name}.framework")
      raise "#{source} not found; update ios/mlkit_simulator.rb" unless File.directory?(source)

      destination = File.join(output_root, name, 'Frameworks')
      FileUtils.mkdir_p(destination)
      FileUtils.cp_r(source, destination)

      binary = File.join(destination, "#{name}.framework", name)
      arm64 = "#{binary}.arm64"
      run('lipo', binary, '-thin', 'arm64', '-output', arm64)
      File.binwrite(arm64, relabel(File.binread(arm64)))
      run('lipo', binary, '-replace', 'arm64', arm64, '-output', binary)
      FileUtils.rm_f(arm64)
    end
  end

  # Points simulator builds at the relabelled copies. This goes through a setting
  # because a simulator-only FRAMEWORK_SEARCH_PATHS would still inherit the
  # originals, and the linker would find those first.
  def use_in_xcconfig(xcconfig)
    updated = xcconfig.gsub(%r{\$\{PODS_ROOT\}/(#{PODS.join('|')})/Frameworks}) do
      "${#{ROOT_SETTING}}/#{Regexp.last_match(1)}/Frameworks"
    end
    return xcconfig if updated == xcconfig

    <<~XCCONFIG
      #{updated.chomp}
      #{ROOT_SETTING} = ${PODS_ROOT}
      #{ROOT_SETTING}[sdk=iphonesimulator*] = ${PODS_ROOT}/#{OUTPUT_DIR}
    XCCONFIG
  end

  # `data` is a Mach-O object or an `ar` archive of them.
  def relabel(data)
    return relabel_object(data, 0) unless data.start_with?("!<arch>\n")

    offset = 8
    while offset + 60 <= data.bytesize
      name = data.byteslice(offset, 16)
      size = data.byteslice(offset + 48, 10).to_i
      # BSD archives store long names ("#1/<length>") in front of the object.
      name_length = name.start_with?('#1/') ? name[3..-1].to_i : 0
      relabel_object(data, offset + 60 + name_length)
      offset += 60 + size + (size % 2)
    end
    data
  end

  def relabel_object(data, start)
    header = data.byteslice(start, 32)
    return data if header.nil? || header.bytesize < 32
    return data unless header.unpack1('L<') == MACHO_64_MAGIC

    command_count = header.unpack('L<8')[4]
    offset = start + 32
    command_count.times do
      command, size, platform = data.byteslice(offset, 12).unpack('L<3')
      if command == LC_BUILD_VERSION && platform == PLATFORM_IOS
        data[offset + 8, 4] = [PLATFORM_IOS_SIMULATOR].pack('L<')
      end
      offset += size
    end
    data
  end

  def run(*command)
    raise "Failed: #{command.join(' ')}" unless system(*command)
  end
end
