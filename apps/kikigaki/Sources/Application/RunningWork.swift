import Domain
import Foundation

/// 裏の処理が今進めている、1つの講演の仕事。講演が消されたか、止められたら途中でやめる。
final class RunningWork: @unchecked Sendable {
  // 下の変数には必ずlockを通して触れる
  private let lock = NSLock()
  private var current: (talkID: Talk.ID, itemID: Int64?, task: Task<Bool, Never>)?
  /// 消された講演。番号は使い回されない。
  private var discarded: Set<Talk.ID> = []

  /// `work` が終わるのを待ち、その結果を返す。`itemID` は、講演の中の1つだけを止めるときの番号。
  func run(
    _ id: Talk.ID, itemID: Int64? = nil, _ work: @escaping @Sendable () async -> Bool
  ) async -> Bool {
    // 始めた仕事を必ず止められるよう、覚えるまでlockを離さない
    let (task, isDiscarded) = lock.withLock {
      let task = Task { await work() }
      current = (id, itemID, task)
      return (task, discarded.contains(id))
    }
    // 仕事を選んでから始めるまでの間に消された
    if isDiscarded { task.cancel() }
    defer { lock.withLock { current = nil } }
    return await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
  }

  /// 消した講演の仕事をやめさせる。終わるのは待たない。
  func discard(_ ids: Set<Talk.ID>) {
    lock.withLock {
      discarded.formUnion(ids)
      if let current, ids.contains(current.talkID) { current.task.cancel() }
    }
  }

  /// 1つの仕事だけをやめさせる。今進めているものでなければ何もしない。
  func cancel(itemID: Int64) {
    lock.withLock {
      if let current, current.itemID == itemID { current.task.cancel() }
    }
  }

  func isDiscarded(_ id: Talk.ID) -> Bool { lock.withLock { discarded.contains(id) } }
}
