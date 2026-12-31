/// Kikigakiを動かしているコンピューター。
public enum HostComputer {
  /// 画面の文に出す呼び名。
  #if os(Windows)
    public static let name = "PC"
  #else
    public static let name = "Mac"
  #endif
}
