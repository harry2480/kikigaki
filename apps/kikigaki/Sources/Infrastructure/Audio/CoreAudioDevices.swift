#if os(macOS)
  import CoreAudio
  import Domain
  import Foundation

  /// Macにつながっているマイクの一覧。
  enum CoreAudioDevices {
    static func microphones() -> [(id: AudioDeviceID, microphone: AudioSource)] {
      AudioObjectID.system.list(kAudioHardwarePropertyDevices).compactMap { id in
        guard inputChannels(id) > 0, let uid = id.string(kAudioDevicePropertyDeviceUID),
          !uid.hasPrefix(TapCapture.devicePrefix), let name = id.string(kAudioObjectPropertyName)
        else { return nil }
        let isBuiltIn =
          id.value(kAudioDevicePropertyTransportType, UInt32(0)) == kAudioDeviceTransportTypeBuiltIn
        return (
          id, AudioSource(id: uid, name: name, kind: isBuiltIn ? .builtInMicrophone : .microphone)
        )
      }
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
      var address = AudioObjectPropertyAddress(
        kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)
      var size: UInt32 = 0
      guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else {
        return 0
      }
      let raw = UnsafeMutableRawPointer.allocate(
        byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
      defer { raw.deallocate() }
      guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
      let list = UnsafeMutableAudioBufferListPointer(
        raw.assumingMemoryBound(to: AudioBufferList.self))
      return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
  }

  extension AudioObjectPropertyAddress {
    init(
      _ selector: AudioObjectPropertySelector,
      _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) {
      self.init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
  }

  /// Core Audioの物が持つ値の読み取り。読めなければnilか空を返す。
  extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    /// `initial` は型を決めるためだけに使う。
    func value<Value: BitwiseCopyable>(
      _ selector: AudioObjectPropertySelector, _ initial: Value
    ) -> Value? {
      var address = AudioObjectPropertyAddress(selector)
      var result = initial
      var size = UInt32(MemoryLayout<Value>.size)
      return AudioObjectGetPropertyData(self, &address, 0, nil, &size, &result) == noErr
        ? result : nil
    }

    func string(_ selector: AudioObjectPropertySelector) -> String? {
      var address = AudioObjectPropertyAddress(selector)
      var result: Unmanaged<CFString>?
      var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
      guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &result) == noErr else {
        return nil
      }
      return result?.takeRetainedValue() as String?
    }

    func list(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
      var address = AudioObjectPropertyAddress(selector)
      var size: UInt32 = 0
      guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr else {
        return []
      }
      var ids = [AudioObjectID](
        repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
      guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &ids) == noErr else {
        return []
      }
      // 調べる間に減ることがある
      return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride))
    }
  }
#endif
