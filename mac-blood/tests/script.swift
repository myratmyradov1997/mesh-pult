#if PULT_TEST
import AppKit

/// Проверки интерфейса: шаги из переменной PULT_SCRIPT (по одному в строке) нажимают настоящие кнопки.
///   click ТЕКСТ        нажать кнопку, название которой начинается с текста
///   tap ключ=знач …    нажать кнопку с такими данными (student, grade, kind, lessonIdx, step, …)
///   see ТЕКСТ          дождаться текста на панели (до 8 с)
///   gone ТЕКСТ         дождаться, что текста нет
///   shot ИМЯ           снимок панели в PULT_SHOTS
extension AppDelegate {
    func runScript() {
        let steps = (ProcessInfo.processInfo.environment["PULT_SCRIPT"] ?? "").split(separator: "\n").map(String.init)
        run(steps, tries: 0)
    }

    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    private var texts: [String] {
        views(contentView).compactMap { ($0 as? NSButton)?.title ?? ($0 as? NSTextField)?.stringValue }
    }

    private func run(_ steps: [String], tries: Int) {
        guard let step = steps.first else { print("OK"); exit(0) }
        let parts = step.split(separator: " ", maxSplits: 1).map(String.init)
        if attempt(parts[0], parts.count > 1 ? parts[1] : "") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.run(Array(steps.dropFirst()), tries: 0) }
        } else if tries < 160 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.run(steps, tries: tries + 1) }
        } else {
            print("НЕ ВЫШЛО: \(step)\nНА ПАНЕЛИ: \(texts.joined(separator: " | "))")
            exit(1)
        }
    }

    private func attempt(_ verb: String, _ arg: String) -> Bool {
        let buttons = views(contentView).compactMap { $0 as? NSButton }
        switch verb {
        case "see": return texts.contains { $0.contains(arg) }
        case "gone": return !texts.contains { $0.contains(arg) }
        case "click":
            guard let b = buttons.first(where: { $0.title == arg }) ?? buttons.first(where: { $0.title.contains(arg) }) else { return false }
            b.performClick(nil)
            return true
        case "tap":
            let want = arg.split(separator: " ").map { $0.split(separator: "=").map(String.init) }
            guard let b = buttons.first(where: { b in
                guard let p = (b as? TagButton)?.payload else { return false }
                return want.allSatisfy { kv in p[kv[0]].map { "\($0)" == kv[1] } ?? false }
            }) else { return false }
            b.performClick(nil)
            return true
        case "shot":
            guard let dir = ProcessInfo.processInfo.environment["PULT_SHOTS"],
                  let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) else { return true }
            contentView.layoutSubtreeIfNeeded()
            contentView.cacheDisplay(in: contentView.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(arg).png"))
            return true
        default: print("неизвестный шаг \(verb)"); exit(2)
        }
    }
}
#endif
