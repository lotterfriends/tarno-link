import 'models.dart';
import 'wall_time.dart';

/// Eine Haushaltsaufgabe zu dem Mal, das ansteht oder erledigt ist.
class ChoreEntry {
  const ChoreEntry.open(this.chore, this.number, this.due, this.claimedBy)
      : turn = null;

  ChoreEntry.done(this.chore, ChoreTurn this.turn)
      : number = turn.number,
        due = turn.due,
        claimedBy = null;

  final Chore chore;

  /// Das wievielte Mal, siehe [ChoreTurn.number].
  final int number;
  final DateTime due;

  /// `null` = offen.
  final ChoreTurn? turn;

  /// Wer sie aus dem Pool übernommen hat.
  final String? claimedBy;

  bool get done => turn != null;

  /// Erledigtes heißt weiter so wie damals.
  String get title => done ? turn!.title : chore.title;
  int get points => done ? turn!.points : chore.points;

  bool overdueOn(DateTime today) => !done && due.isBefore(today);

  /// Wer sie erledigt hat, übernommen hat oder fest dafür zuständig ist, in
  /// dieser Reihenfolge; niemand = im Pool. Wer nicht mehr zur Familie gehört,
  /// ist für nichts mehr zuständig.
  List<Person> people(AppData data) {
    if (done) return [?data.person(turn!.doneBy)];
    final assigned = data.choreAssignees(chore);
    if (assigned.isNotEmpty) return assigned;
    return data.activePeople([?claimedBy]);
  }

  /// Darf man sie sich nehmen?
  bool isFree(AppData data) => !done && people(data).isEmpty;

  /// Aus dem Pool übernommen, nicht fest zugeordnet.
  bool isClaimed(AppData data) =>
      !done && data.choreAssignees(chore).isEmpty && people(data).isNotEmpty;
}

/// Punktestand einer Person.
class ChoreScore {
  const ChoreScore(this.person, this.points, this.level, this.number, this.next);

  final Person person;
  final int points;
  final ChoreLevel level;

  /// Das wievielte Level, ab 1.
  final int number;

  /// `null` = das höchste ist erreicht.
  final ChoreLevel? next;

  /// Anteil des Wegs zum nächsten Level.
  double get progress => next == null
      ? 1
      : (points - level.points) / (next!.points - level.points);
}

extension Chores on AppData {
  Chore? chore(String? id) => table(Kind.chore)[id] as Chore?;

  ChoreTurn? choreTurn(String choreId, int number) =>
      table(Kind.choreTurn)[ChoreTurn.idOf(choreId, number)] as ChoreTurn?;

  ChoreClaim? _claim(String choreId, int number) =>
      table(Kind.choreClaim)[ChoreTurn.idOf(choreId, number)] as ChoreClaim?;

  Iterable<ChoreTurn> get _turns =>
      table(Kind.choreTurn).values.cast<ChoreTurn>();

  List<Person> activePeople(Iterable<String> ids) => {
        for (final id in ids)
          if (person(id) case final p? when !(p is Member && p.removed)) p,
      }.toList();

  List<Person> choreAssignees(Chore c) => activePeople(c.personIds);

  /// Aufgaben in der Reihenfolge des Anlegens, je mit dem zuletzt erledigten
  /// Mal ab dem, das in der Aufgabe steht.
  Iterable<(Chore, ChoreTurn?)> get _latest {
    final latest = <String, ChoreTurn>{};
    for (final t in _turns) {
      final c = chore(t.choreId);
      if (c == null || t.number < c.turn) continue;
      if (t.number > (latest[c.id]?.number ?? -1)) latest[c.id] = t;
    }
    final all = table(Kind.chore).values.cast<Chore>().toList()
      ..sort((a, b) => a.sort.compareTo(b.sort));
    return [for (final c in all) (c, latest[c.id])];
  }

  ChoreEntry? _open(Chore c, ChoreTurn? last) {
    final number = last == null ? c.turn : last.number + 1;
    final due = last == null ? c.due : last.next;
    return due == null
        ? null
        : ChoreEntry.open(
            c, number, due, _claim(c.id, number)?.personId);
  }

  /// Nummer des Mals, das bei [c] als nächstes kommt.
  int nextChoreNumber(Chore c) => switch (
          _latest.where((e) => e.$1.id == c.id).firstOrNull?.$2) {
        final last? => last.number + 1,
        null => c.turn,
      };

  /// Was ansteht, je Aufgabe einmal, das Älteste zuerst. Leer, wenn das Modul
  /// aus ist.
  List<ChoreEntry> get openChores => !isOn(AppModule.chores)
      ? const []
      : ([for (final (c, last) in _latest) ?_open(c, last)]
        ..sort((a, b) {
          final by = a.due.compareTo(b.due);
          return by != 0
              ? by
              : a.title.toLowerCase().compareTo(b.title.toLowerCase());
        }));

  ChoreEntry? openChore(String id) =>
      openChores.where((e) => e.chore.id == id).firstOrNull;

  /// Einmalige Aufgaben, die erledigt sind.
  List<Chore> get finishedChores => !isOn(AppModule.chores)
      ? const []
      : [
          for (final (c, last) in _latest)
            if (_open(c, last) == null) c,
        ];

  /// Alles Erledigte von Aufgaben, die es noch gibt. Leer, wenn das Modul aus
  /// ist.
  List<ChoreEntry> get doneChores => !isOn(AppModule.chores)
      ? []
      : [
          for (final t in _turns)
            if (chore(t.choreId) case final c?) ChoreEntry.done(c, t),
        ];

  /// Alles Erledigte, auch von gelöschten Aufgaben, das Neueste zuerst.
  List<ChoreTurn> get choreHistory => _turns.toList()
    ..sort((a, b) => b.doneAt.compareTo(a.doneAt));

  /// Lässt sich [e] am Tag [day] abhaken? Wer eine Aufgabe erledigt hat, kann
  /// das nächste Mal nicht am selben Tag vorziehen: Sonst ließen sich mit ihr
  /// beliebig viele Punkte sammeln.
  bool canFinish(ChoreEntry e, DateTime day) {
    final last = choreTurn(e.chore.id, e.number - 1);
    return !e.due.isAfter(day) || last == null || _doneOn(last) != day;
  }

  DateTime _doneOn(ChoreTurn t) =>
      dayOf(DateTime.fromMillisecondsSinceEpoch(t.doneAt));

  /// Hakt das Mal [number] der Aufgabe [id] ab, die Punkte bekommt [personId].
  /// `false`, wenn es nicht mehr ansteht, weil jemand schneller war, oder
  /// [canFinish] es nicht zulässt.
  bool finishChore(String id, int number, String? personId,
      {required DateTime at}) {
    final open = openChore(id);
    if (open == null ||
        open.number != number ||
        !canFinish(open, dayOf(at))) {
      return false;
    }
    final c = open.chore;
    put(ChoreTurn(
      sort: newSort(),
      choreId: id,
      number: number,
      title: c.title,
      points: c.points,
      due: open.due,
      doneBy: personId,
      doneAt: at.millisecondsSinceEpoch,
      next: c.nextAfter(open.due, dayOf(at)),
    ));
    return true;
  }

  /// Nimmt das Erledigen zurück, samt Punkten. War es das letzte Mal, steht die
  /// Aufgabe wieder an.
  void reopenChore(String id, int number) {
    final t = choreTurn(id, number);
    if (t == null) return;
    table(Kind.choreTurn).remove(t.id);
    // Seit dem Erledigen bearbeitet: Dabei wurde das nächste Mal eingetragen.
    final c = chore(id);
    if (c != null &&
        c.turn == number + 1 &&
        choreTurn(id, c.turn) == null) {
      put(c.at(number, t.due));
    }
  }

  /// Übernimmt das Mal [number] der Aufgabe [id] aus dem Pool. `false`, wenn
  /// sie nicht mehr zu haben ist.
  bool claimChore(String id, int number, String personId) {
    final open = openChore(id);
    if (open == null || open.number != number || !open.isFree(this)) {
      return false;
    }
    put(ChoreClaim(
        sort: newSort(), choreId: id, number: number, personId: personId));
    return true;
  }

  /// Legt sie zurück in den Pool.
  void releaseChore(String id, int number) =>
      table(Kind.choreClaim).remove(ChoreTurn.idOf(id, number));

  List<ChoreLevel> get choreLevels =>
      (table(Kind.choreLevels)[ChoreLevels.theId] as ChoreLevels?)?.levels ??
      ChoreLevels.standard;

  /// Punktestand aller, der höchste zuerst.
  List<ChoreScore> get choreScores {
    final points = <String, int>{};
    for (final t in _turns) {
      final id = person(t.doneBy)?.id;
      if (id != null) points[id] = (points[id] ?? 0) + t.points;
    }
    final levels = choreLevels;
    ChoreScore score(Person p) {
      final n = points[p.id] ?? 0;
      final at = levels.lastIndexWhere((l) => l.points <= n);
      return ChoreScore(p, n, levels[at], at + 1,
          at + 1 < levels.length ? levels[at + 1] : null);
    }

    final all = [for (final p in people) score(p)];
    // Bei Gleichstand bleibt die Reihenfolge der Familie.
    final order = {for (final (i, s) in all.indexed) s: i};
    return all
      ..sort((a, b) {
        final by = b.points.compareTo(a.points);
        return by != 0 ? by : order[a]!.compareTo(order[b]!);
      });
  }

  ChoreScore? choreScore(String? personId) {
    final id = person(personId)?.id;
    return id == null
        ? null
        : choreScores.where((s) => s.person.id == id).firstOrNull;
  }
}
