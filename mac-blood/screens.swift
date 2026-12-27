import AppKit
import Foundation

// Разделы пульта: дни, оценка нескольким, КТП, «без д/з» вперёд, вход.

enum Screen: String { case lessons, ktp, homework }

/// «Оценка нескольким»: какая оценка и кому
struct ManyMarks {
    var grade = 5
    var students: Set<Int> = []
}

struct KtpRow {
    let id: Int
    let group: String
    let needs: Bool
    var note = ""            // итог обновления
}

struct HomeworkRow {
    let id: Int
    let group: String
    var missing: [String]    // даты YYYY-MM-DD
    var note = ""
}

/// Массовое действие: выполняется по одной группе, останавливается между группами
struct Job {
    let screen: Screen
    let total: Int
    var done = 0
    var bad = 0
    var name = ""
    var stop = false
}

/// Содержимое прокрутки начинается сверху
final class TopStackView: NSStackView {
    override var isFlipped: Bool { true }
}

private func dateOf(_ iso: String) -> Date? {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.date(from: iso)
}

private func text(_ d: Date, _ format: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "ru_RU")
    f.dateFormat = format
    return f.string(from: d)
}

func isoOf(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: d)
}

/// 1 урок, 2 урока, 5 уроков
func count(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    let t = n % 100, o = n % 10
    return "\(n) " + (t >= 11 && t <= 14 ? many : o == 1 ? one : o >= 2 && o <= 4 ? few : many)
}

// MARK: - Действия

extension AppDelegate {
    var dayArgs: [String] { viewDay.map { ["--day", $0] } ?? [] }

    func headerLine() -> String {
        if needsLogin { return "Нужен вход в МЭШ" }
        if let d = viewDay.flatMap(dateOf) { return "Открыт другой день: \(text(d, "EE, d MMMM").lowercased())" }
        var h = lessons.isEmpty ? (dayLoaded ? "Сегодня уроков нет" : "Пульт МЭШ") : count(lessons.count, "урок", "урока", "уроков")
        if lessons.contains(where: { $0.isCurrent }) { h += " · 🟢 идёт урок" }
        if !tokenExp.isEmpty {
            let today = isoOf(Date())
            h += " · вход до " + (tokenExp.hasPrefix(today) ? String(tokenExp.suffix(5)) : tokenExp.dropFirst(5).replacingOccurrences(of: "-", with: "."))
        }
        return h
    }

    func studentName(_ id: Int) -> String {
        for list in studentsCache.values {
            if let s = list.first(where: { $0["id"] as? Int == id }) { return s["name"] as? String ?? "№\(id)" }
        }
        return "№\(id)"
    }

    // MARK: дни

    /// nil — сегодня. Раскрытые уроки и незаконченные отметки прошлого дня сбрасываются.
    func setDay(_ iso: String?, refresh: Bool = true) {
        viewDay = iso == isoOf(Date()) ? nil : iso
        lessons = []
        dayLoaded = false
        dayFailed = false
        expandedKeys.removeAll()
        blockChoice.removeAll()
        rollCall.removeAll()
        markMany.removeAll()
        sickCache.removeAll()
        resultLine = ""
        rerender()
        if refresh { refreshAll() }
    }

    @objc func doDayStep(_ sender: TagButton) {
        guard let step = sender.payload?["step"] as? Int else { return }
        guard step != 0 else { setDay(nil); return }
        let from = viewDay.flatMap(dateOf) ?? Date()
        if let d = Calendar.current.date(byAdding: .day, value: step, to: from) { setDay(isoOf(d)) }
    }

    @objc func doPin(_ sender: NSButton) {
        pinned.toggle()
        resultLine = pinned ? "📌 пульт закреплён: сам не спрячется" : "пульт снова прячется сам"
        rerender()
    }

    // MARK: «без д/з» для одного урока

    @objc func doLessonNoHW(_ sender: TagButton) {
        guard let lid = sender.payload?["lessonId"] as? Int else { return }
        perform(kind: "nohomework", lessonIds: [lid], name: sender.payload?["name"] as? String ?? "")
    }

    // MARK: оценка нескольким

    @objc func doManyStart(_ sender: TagButton) {
        guard let k = sender.payload?["expKey"] as? String else { return }
        markMany[k] = ManyMarks()
        rerender()
    }

    @objc func doManyGrade(_ sender: TagButton) {
        guard let k = sender.payload?["expKey"] as? String, let g = sender.payload?["grade"] as? Int else { return }
        markMany[k]?.grade = g
        rerender()
    }

    @objc func doManyToggle(_ sender: TagButton) {
        guard let k = sender.payload?["expKey"] as? String, let sid = sender.payload?["student"] as? Int,
              var m = markMany[k] else { return }
        if m.students.remove(sid) == nil { m.students.insert(sid) }
        markMany[k] = m
        rerender()
    }

    @objc func doManyAll(_ sender: TagButton) {
        guard let k = sender.payload?["expKey"] as? String, let ids = sender.payload?["students"] as? [Int],
              let m = markMany[k] else { return }
        markMany[k]?.students = m.students == Set(ids) ? [] : Set(ids)
        rerender()
    }

    @objc func doManyCancel(_ sender: TagButton) {
        guard let k = sender.payload?["expKey"] as? String else { return }
        markMany[k] = nil
        rerender()
    }

    @objc func doManySubmit(_ sender: TagButton) {
        guard let k = sender.payload?["expKey"] as? String, let lid = sender.payload?["lessonId"] as? Int,
              let m = markMany[k], !m.students.isEmpty else { return }
        markMany[k] = nil
        let ids = m.students.sorted()
        let who = ids.count == 1 ? studentName(ids[0]) : count(ids.count, "ученик", "ученика", "учеников")
        perform(kind: "mark", studentIds: ids, grade: m.grade, lessonIds: [lid],
                name: ids.count == 1 ? who : "оценка \(m.grade): \(who)")
    }

    // MARK: разделы

    @objc func doTab(_ sender: TagButton) {
        guard let s = (sender.payload?["screen"] as? String).flatMap(Screen.init(rawValue:)) else { return }
        openScreen(s)
    }

    func openScreen(_ s: Screen) {
        screen = s
        confirming = nil
        screenError = ""
        rerender()
        loadScreen(s, force: false)
    }

    /// КТП и «без д/з» читаются при открытии раздела и по кнопке «Обновить»
    func loadScreen(_ s: Screen, force: Bool) {
        guard s != .lessons, loadingScreen == nil, job == nil else { return }
        if !force, s == .ktp ? ktp != nil : homework != nil { return }
        loadingScreen = s
        screenError = ""
        rerender()
        let months = homeworkMonths
        let args = s == .ktp ? ["ktp", "publish", "--all"] : ["homework", "fill", "--months", String(months)]
        bridge(args) { [weak self] res in
            guard let self else { return }
            self.loadingScreen = nil
            switch res {
            case .success(let d):
                self.needsLogin = false
                if s == .ktp { self.applyKtp(d) } else { self.applyHomework(d) }
            case .failure(let e):
                self.screenError = e.localizedDescription
            }
            self.rerender()
            // пока ждали, открыли другой раздел или сменили срок
            if s == .homework, months != self.homeworkMonths { self.loadScreen(.homework, force: true) }
            else if self.screen != s { self.loadScreen(self.screen, force: false) }
        }
    }

    private func applyKtp(_ d: [String: Any]) {
        let notes = Dictionary((ktp ?? []).map { ($0.id, $0.note) }, uniquingKeysWith: { a, _ in a })
        ktp = ((d["plans"] as? [[String: Any]]) ?? []).compactMap { p in
            guard let id = p["id"] as? Int else { return nil }
            return KtpRow(id: id, group: clean(p["group"]), needs: p["needs_recalc"] as? Bool ?? false, note: notes[id] ?? "")
        }.sorted { $0.group.localizedStandardCompare($1.group) == .orderedAscending }
    }

    private func applyHomework(_ d: [String: Any]) {
        homeworkUntil = d["to"] as? String ?? ""
        let notes = Dictionary((homework ?? []).map { ($0.id, $0.note) }, uniquingKeysWith: { a, _ in a })
        homework = ((d["groups"] as? [[String: Any]]) ?? []).compactMap { g in
            guard let id = g["group_id"] as? Int else { return nil }
            let broken = (g["failed"] as? Int ?? 0) > 0
            return HomeworkRow(id: id, group: clean(g["group"]), missing: g["missing"] as? [String] ?? [],
                               note: broken ? "⚠️ МЭШ не отдал уроки" : notes[id] ?? "")
        }.sorted { $0.group.localizedStandardCompare($1.group) == .orderedAscending }
    }

    /// В названиях групп МЭШ встречаются двойные пробелы
    private func clean(_ name: Any?) -> String {
        (name as? String ?? "?").split(separator: " ").joined(separator: " ")
    }

    @objc func doKtpMore(_ sender: TagButton) { ktpShowAll.toggle(); rerender() }

    @objc func doMonths(_ sender: TagButton) {
        guard let n = sender.payload?["months"] as? Int, n != homeworkMonths, job == nil else { return }
        homeworkMonths = n
        homework = nil
        confirming = nil
        loadScreen(.homework, force: true)
        rerender()
    }

    // MARK: массовые действия — только после «Да»

    @objc func doAsk(_ sender: TagButton) {
        confirming = sender.payload?["ask"] as? String
        rerender()
    }

    @objc func doNo(_ sender: TagButton) { confirming = nil; rerender() }

    @objc func doYes(_ sender: TagButton) {
        guard let ids = sender.payload?["ids"] as? [Int], !ids.isEmpty, job == nil, loadingScreen == nil else { return }
        confirming = nil
        job = Job(screen: screen, total: ids.count)
        if screen == .ktp { ktp = ktp?.map { var r = $0; if ids.contains(r.id) { r.note = "" }; return r } }
        nextInJob(ids)
    }

    @objc func doStop(_ sender: TagButton) { job?.stop = true; rerender() }

    private func nextInJob(_ ids: [Int]) {
        guard let j = job else { return }
        guard let id = ids.first, !j.stop else { finishJob(); return }
        let isKtp = j.screen == .ktp
        job?.name = (isKtp ? ktp?.first { $0.id == id }?.group : homework?.first { $0.id == id }?.group) ?? ""
        rerender()
        let args = isKtp ? ["ktp", "publish", "--ids", String(id), "--yes"]
                         : ["homework", "fill", "--months", String(homeworkMonths), "--group-ids", String(id), "--yes"]
        bridge(args, on: jobQueue) { [weak self] res in
            guard let self else { return }
            var note = "", bad = false
            switch res {
            case .failure(let e): (note, bad) = ("⚠️ \(e.localizedDescription)", true)
            case .success(let d):
                if isKtp {
                    let p = (d["plans"] as? [[String: Any]])?.first
                    let warnings = p?["warnings"] as? [String] ?? []
                    if p == nil { (note, bad) = ("⚠️ КТП не найден", true) }
                    else if p?["ok"] as? Bool != true { (note, bad) = ("⚠️ \(p?["error"] as? String ?? "не обновлён")", true) }
                    else if !warnings.isEmpty { (note, bad) = ("⚠️ " + warnings.joined(separator: "; "), true) }
                    else { note = "✅ обновлён" }
                } else {
                    let added = d["added"] as? Int ?? 0, failed = d["failed"] as? Int ?? 0
                    bad = failed > 0
                    note = failed > 0 ? "⚠️ поставлено \(added), не прошло \(failed)" : "✅ поставлено: \(added)"
                }
            }
            if isKtp, let i = self.ktp?.firstIndex(where: { $0.id == id }) { self.ktp?[i].note = note }
            if !isKtp, let i = self.homework?.firstIndex(where: { $0.id == id }) { self.homework?[i].note = note }
            self.job?.done += 1
            if bad { self.job?.bad += 1 }
            // вход пропал — остальные тоже не пройдут
            if self.needsLogin { self.job?.stop = true }
            self.nextInJob(Array(ids.dropFirst()))
        }
    }

    private func finishJob() {
        guard let j = job else { return }
        job = nil
        let what = j.screen == .ktp ? "КТП" : "Без д/з"
        let good = j.done - j.bad
        resultLine = (j.bad == 0 && j.done == j.total ? "✅ " : "⚠️ ") + "\(what): готово \(good) из \(j.total)"
            + (j.bad > 0 ? ", не прошло \(j.bad)" : "") + (j.done < j.total ? ", остановлено" : "")
        rerender()
        // перечитать из МЭШ: показать то, что там на самом деле
        loadScreen(j.screen, force: true)
        if j.screen == .ktp { refreshAll() }
    }

    // MARK: вход

    @objc func doOpenSite(_ sender: TagButton) {
        guard let site = URL(string: "https://school.mos.ru") else { return }
        // вход читается только из Helium и Chrome — открываем в них, а не в браузере по умолчанию
        for id in ["net.imput.helium", "com.google.Chrome"] {
            if let browser = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.open([site], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
                return
            }
        }
        NSWorkspace.shared.open(site)
    }

    @objc func doTakeLogin(_ sender: TagButton) {
        resultLine = "беру вход из браузера…"
        rerender()
        bridge(["token", "browser"]) { [weak self] res in
            guard let self else { return }
            switch res {
            case .success(let d):
                self.needsLogin = false
                self.resultLine = "✅ вход из \(d["browser"] as? String ?? "браузера")"
                self.refreshAll()
                if self.screen != .lessons { self.loadScreen(self.screen, force: true) }
            case .failure(let e):
                self.resultLine = "⚠️ \(e.localizedDescription)"
            }
            self.rerender()
        }
    }
}

// MARK: - Вид

private let faint = NSColor.white.withAlphaComponent(0.6)
private let teal = NSColor.systemTeal.withAlphaComponent(0.40)
private let orange = NSColor.systemOrange.withAlphaComponent(0.45)

extension PanelView {
    private var wide: CGFloat { cfg.panelWidth - 28 }

    private func add(_ v: NSView) { documentStack.addArrangedSubview(v) }

    private func line(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        return row
    }

    /// Подпись, которая занимает всё свободное место строки и обрезается в конце
    private func name(_ s: String, width: CGFloat, color: NSColor = .white) -> NSTextField {
        let l = label(s, size: 12, bold: false, color: color)
        l.lineBreakMode = .byTruncatingTail
        l.toolTip = s
        l.widthAnchor.constraint(equalToConstant: width).isActive = true
        return l
    }

    /// Пояснение в несколько строк
    private func note(_ s: String, color: NSColor = faint) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: 11)
        l.textColor = color
        l.isSelectable = false
        l.widthAnchor.constraint(equalToConstant: wide - 8).isActive = true
        return l
    }

    func buildTabs() {
        guard let app else { return }
        tabBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let needs = app.ktp?.filter { $0.needs }.count ?? 0
        for (s, title) in [(Screen.lessons, "Уроки"), (.ktp, needs > 0 ? "КТП · \(needs)" : "КТП"), (.homework, "Без д/з вперёд")] {
            tabBar.addArrangedSubview(smallButton(title, action: #selector(AppDelegate.doTab(_:)), payload: ["screen": s.rawValue],
                                                  bg: app.screen == s ? teal : NSColor.white.withAlphaComponent(0.06)))
        }
        if let j = app.job, j.screen != app.screen {
            tabBar.addArrangedSubview(label("идёт \(j.done) из \(j.total)", size: 11, bold: false, color: .systemYellow))
        }
    }

    func addDayRow() {
        guard let app else { return }
        let day = app.viewDay.flatMap(dateOf) ?? Date()
        let step = { (title: String, n: Int) in
            self.smallButton(title, action: #selector(AppDelegate.doDayStep(_:)), payload: ["step": n])
        }
        var row: [NSView] = [step("‹", -1),
                             label((app.viewDay == nil ? "Сегодня, " : "") + text(day, "EE, d MMMM").lowercased(), size: 12, bold: true,
                                   color: app.viewDay == nil ? .white : .systemOrange),
                             step("›", 1)]
        if app.viewDay != nil { row.append(step("Сегодня", 0)) }
        add(line(row))
    }

    func addLoginRow() {
        add(note("МЭШ не принимает вход. Открой school.mos.ru в Helium или Chrome, войди как учитель и нажми «Взять вход».", color: .systemOrange))
        add(line([smallButton("Открыть school.mos.ru", action: #selector(AppDelegate.doOpenSite(_:)), payload: [:]),
                  smallButton("Взять вход", action: #selector(AppDelegate.doTakeLogin(_:)), payload: [:], bg: teal)]))
    }

    /// «Оценка нескольким»: выбрать оценку, отметить учеников, поставить одним нажатием
    func renderMany(into wrap: NSStackView, students: [[String: Any]], lesson: Lesson, block: [Lesson],
                    activeIdx: Int, expKey: String, many: ManyMarks) {
        guard let app, let lid = lesson.scheduleLessonId else { return }
        let where_ = block.count > 1 ? " (урок \(activeIdx + 1)-й)" : ""
        wrap.addArrangedSubview(indented([label("Оценка\(where_):", size: 11, bold: false, color: faint)] + [5, 4, 3, 2].map { g in
            smallButton(String(g), action: #selector(AppDelegate.doManyGrade(_:)), payload: ["expKey": expKey, "grade": g],
                        bg: many.grade == g ? teal : NSColor.white.withAlphaComponent(0.10))
        }))
        var present: [Int] = []
        for st in students {
            guard let id = st["id"] as? Int, let who = st["name"] as? String else { continue }
            let away = app.absenceCache[lid]?[id] != nil || app.sickCache[lesson.groupId]?[id] != nil
            if !away { present.append(id) }
            let marks = app.gradesCache[lid]?[id] ?? []
            let on = many.students.contains(id)
            let title = (on ? "\(many.grade) · " : "") + who + (marks.isEmpty ? "" : " — уже \(marks.joined(separator: ", "))")
                + (away ? " — нет на уроке" : "")
            wrap.addArrangedSubview(indented([smallButton(title, action: #selector(AppDelegate.doManyToggle(_:)),
                                                          payload: ["expKey": expKey, "student": id],
                                                          bg: on ? teal : NSColor.white.withAlphaComponent(0.04),
                                                          color: away && !on ? faint : .white, width: cfg.panelWidth - 80)]))
        }
        let n = many.students.count
        wrap.addArrangedSubview(indented([
            smallButton("Поставить \(many.grade) (\(n))", action: #selector(AppDelegate.doManySubmit(_:)),
                        payload: ["expKey": expKey, "lessonId": lid], bg: teal.withAlphaComponent(n == 0 ? 0.12 : 0.45)),
            smallButton("Все, кто на уроке", action: #selector(AppDelegate.doManyAll(_:)), payload: ["expKey": expKey, "students": present]),
            smallButton("Отмена", action: #selector(AppDelegate.doManyCancel(_:)), payload: ["expKey": expKey]),
        ]))
    }

    /// Кнопка массового действия: сначала вопрос, потом «Да»
    private func askRow(key: String, title: String, question: String, ids: [Int]) -> NSView {
        if app?.confirming == key {
            return line([label(question, size: 11, bold: true, color: .systemOrange),
                         smallButton("Да", action: #selector(AppDelegate.doYes(_:)), payload: ["ids": ids], bg: orange),
                         smallButton("Нет", action: #selector(AppDelegate.doNo(_:)), payload: [:])])
        }
        return smallButton(title, action: #selector(AppDelegate.doAsk(_:)), payload: ["ask": key], bg: teal)
    }

    /// Ход работы, загрузка или ошибка раздела. true — строки раздела можно показывать.
    private func addState(_ s: Screen, loading: String, loaded: Bool) -> Bool {
        guard let app else { return false }
        if let j = app.job, j.screen == s {
            add(line([label(j.stop ? "Останавливаюсь после: \(j.name)" : "\(j.done + 1) из \(j.total): \(j.name)", size: 12, bold: true, color: .systemYellow),
                      smallButton("Стоп", action: #selector(AppDelegate.doStop(_:)), payload: [:])]))
        } else if app.loadingScreen == s {
            add(label(loading, size: 11, bold: false, color: faint))
        }
        if !app.screenError.isEmpty, !app.needsLogin { add(note("⚠️ \(app.screenError)", color: .systemOrange)) }
        return loaded
    }

    /// Группа, итог и кнопка справа
    private func groupRow(_ title: String, _ detail: String, note: String, key: String, action: String, id: Int, active: Bool) -> NSView {
        let busy = app?.job != nil || app?.loadingScreen != nil
        if app?.confirming == key {
            return line([name(title, width: wide - 190),
                         smallButton("Да, \(action.lowercased())", action: #selector(AppDelegate.doYes(_:)), payload: ["ids": [id]], bg: orange),
                         smallButton("Нет", action: #selector(AppDelegate.doNo(_:)), payload: [:])])
        }
        let l = name(title, width: 180)
        l.lineBreakMode = .byTruncatingMiddle   // группы одного предмета различаются концом названия
        let d = name(note.isEmpty ? detail : note, width: wide - 180 - 100,
                     color: note.hasPrefix("⚠️") ? .systemOrange : faint)
        var row: [NSView] = [l, d]
        if active, !busy { row.append(smallButton(action, action: #selector(AppDelegate.doAsk(_:)), payload: ["ask": key])) }
        return line(row)
    }

    func buildKtp() {
        guard let app, addState(.ktp, loading: "Загружаю КТП…", loaded: app.ktp != nil), let rows = app.ktp else { return }
        let need = rows.filter { $0.needs }, calm = rows.filter { !$0.needs }
        if app.job == nil {
            if need.isEmpty {
                add(label(rows.isEmpty ? "КТП не найдены" : "✅ Все КТП в порядке: \(rows.count)", size: 12, bold: true, color: .white))
            } else {
                add(note("МЭШ просит пересчитать даты: \(need.count) из \(rows.count). «Обновить» — это пересчитать даты, достроить и опубликовать."))
                add(askRow(key: "ktp-all", title: "Обновить все, где нужно (\(need.count))",
                           question: "Изменить \(need.count) КТП в журнале?", ids: need.map(\.id)))
            }
        }
        for r in need { add(groupRow(r.group, "нужен пересчёт", note: r.note, key: "ktp-\(r.id)", action: "Обновить", id: r.id, active: true)) }
        guard !calm.isEmpty else { return }
        add(smallButton((app.ktpShowAll ? "▾" : "▸") + " В порядке: \(calm.count)", action: #selector(AppDelegate.doKtpMore(_:)), payload: [:],
                        bg: NSColor.white.withAlphaComponent(0.04)))
        for r in calm where app.ktpShowAll || !r.note.isEmpty {
            add(groupRow(r.group, "в порядке", note: r.note, key: "ktp-\(r.id)", action: "Обновить", id: r.id, active: true))
        }
    }

    func buildHomework() {
        guard let app else { return }
        if app.job == nil {
            add(line([label("На сколько вперёд:", size: 11, bold: false, color: faint)] + [1, 2, 3].map { n in
                smallButton("\(n) мес.", action: #selector(AppDelegate.doMonths(_:)), payload: ["months": n],
                            bg: app.homeworkMonths == n ? teal : NSColor.white.withAlphaComponent(0.10))
            }))
        }
        guard addState(.homework, loading: "Сверяю уроки и отметки…", loaded: app.homework != nil), let rows = app.homework else { return }
        let need = rows.filter { !$0.missing.isEmpty }
        let dates = need.reduce(0) { $0 + $1.missing.count }
        let until = dateOf(app.homeworkUntil).map { text($0, "d MMMM") } ?? ""
        if app.job == nil {
            if need.isEmpty {
                add(label("✅ «Без д/з» стоит на всех уроках до \(until)", size: 12, bold: true, color: .white))
            } else {
                add(note("Без отметки \(count(dates, "дата", "даты", "дат")) до \(until). Снять «без д/з» потом можно только в журнале МЭШ."))
                add(askRow(key: "hw-all", title: "Проставить всем (\(dates))",
                           question: "Поставить «без д/з» на \(count(dates, "дату", "даты", "дат"))?", ids: need.map(\.id)))
            }
        }
        for r in rows where !r.missing.isEmpty || !r.note.isEmpty {
            let days = r.missing.compactMap(dateOf).map { text($0, "dd.MM") }.joined(separator: ", ")
            add(groupRow(r.group, "\(r.missing.count): \(days)", note: r.note, key: "hw-\(r.id)", action: "Проставить", id: r.id, active: !r.missing.isEmpty))
        }
    }
}
