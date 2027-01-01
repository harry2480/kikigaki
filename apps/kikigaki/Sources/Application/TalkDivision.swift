import Domain

// 1つの録音に入った、複数の講演を分ける機能(F20)。
extension KikigakiService {
  /// 区切りの候補を探す。見つかるまでと、分け方を決めるまでは、ノートを作らない。
  public func findDivision(_ id: Talk.ID) async throws {
    guard try await parts.talks.find(id) != nil else { throw RepositoryError.notFound }
    try await division.request(id)
  }

  /// 分けずに、1つの講演として使う。
  public func dismissDivision(_ id: Talk.ID) async throws {
    guard try await parts.talks.find(id) != nil else { throw RepositoryError.notFound }
    try await division.dismiss(id)
    wakeTalkWorks()
  }

  /// 確かめた範囲で分ける。元の講演は変えずに残し、文を写した新しい講演を作る。
  public func divide(_ id: Talk.ID, into ranges: [DivisionPart]) async throws -> [Talk] {
    guard let talk = try await parts.talks.find(id) else { throw RepositoryError.notFound }
    guard talk.divisionStatus == .done else { throw RepositoryError.notAllowed }
    let order = try await parts.segments.all(talkID: id).map(\.id)
    let ranges = ranges.map {
      DivisionPart(
        first: $0.first, last: $0.last, name: DivisionRules.normalize($0.name),
        isRepeated: $0.isRepeated, isSure: $0.isSure)
    }
    guard DivisionRules.isValid(ranges, order: order) else {
      throw ServiceError.invalid("講演の範囲が重なっているか、順番が逆です。始まりと終わりを確かめてください")
    }
    let created = try await parts.divisions.apply(talkID: id, parts: ranges)
    for talk in created { board.add(.talk(talk.id)) }
    board.add(.talk(id))
    parts.log.record("講演を分割: 講演\(id)を\(created.count)件に")
    wakeTalkWorks()
    return created
  }

  /// 分けた講演をすべて消し、元の講演に戻す。分け方の確認からやり直せる。
  public func undoDivision(_ id: Talk.ID) async throws {
    guard let talk = try await parts.talks.find(id) else { throw RepositoryError.notFound }
    guard talk.divisionStatus == .applied else { throw RepositoryError.notAllowed }
    // 分けた講演を、さらに分けていることもある
    var made: Set<Talk.ID> = []
    var origins = [id]
    while let origin = origins.popLast() {
      let ids = try await parts.divisions.divided(from: origin).map(\.id)
      made.formUnion(ids)
      origins += ids
    }
    try await deleteTalks(made)
  }
}
