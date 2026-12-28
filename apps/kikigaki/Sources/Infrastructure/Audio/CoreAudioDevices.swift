#if os(macOS)
  import CoreAudio
  import Domain
  import Foundation

  /// Macにつながっているマイクの一覧。
  enum CoreAudioDevices {
    static func microphones() -> [(id: AudioDeviceID, microphone: Microphone)] {
      deviceIDs().compactMap { id in
        guard inputChannels(id) > 0, let uid = string(id, kAudioDevicePropertyDeviceUID),
          let name = string(id, kAudioObjectPropertyName)
        else { return nil }
        let transport: UInt32 = value(id, kAudioDevicePropertyTransportType) ?? 0
        return (
          id,
          Microphone(
            id: uid, name: name, isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn)
        )
      }
    }

    private static func address(
      _ selector: AudioObjectPropertySelector,
      _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
      .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func deviceIDs() -> [AudioDeviceID] {
      let system = AudioObjectID(kAudioObjectSystemObject)
      var address = address(kAudioHardwarePropertyDevices)
      var size: UInt32 = 0
      guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else {
        return []
      }
      var ids = [AudioDeviceID](
        repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
      guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else {
        return []
      }
      return ids
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
      var address = address(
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

    private static func value(
      _ id: AudioDeviceID, _ selector: AudioObjectPropertySelector
    ) -> UInt32? {
      var address = address(selector)
      var result: UInt32 = 0
      var size = UInt32(MemoryLayout<UInt32>.size)
      return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr
        ? result : nil
    }

    private static func string(
      _ id: AudioDeviceID, _ selector: AudioObjectPropertySelector
    ) -> String? {
      var address = address(selector)
      var result: Unmanaged<CFString>?
      var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
      guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr else {
        return nil
      }
      return result?.takeRetainedValue() as String?
    }
  }
#endif
