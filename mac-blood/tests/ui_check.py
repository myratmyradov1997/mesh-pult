"""Проверка пульта целиком: настоящие кнопки → программа mesh → учебный сервер.

    python3 tests/ui_check.py [ПАПКА_ДЛЯ_СНИМКОВ]     сначала ./build.sh

Настоящий МЭШ не используется: адрес сервера, токен и домашняя папка подменены.
"""
import os
import subprocess
import sys
import tempfile
import threading
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BLOOD = subprocess.run([os.path.join(ROOT, "find_mesh_blood.sh")], capture_output=True, text=True, check=True).stdout.strip()
sys.path.insert(0, os.path.join(BLOOD, "compare"))
import mock_mesh as mm

SHOTS = sys.argv[1] if len(sys.argv) > 1 else ""
YESTERDAY = (date.today() - timedelta(days=1)).isoformat()
FIRST = "click 08:30"
P = "/api/ej/plan/teacher/v1/calendar_plans"


def posts(w, part): return [r for r in w if r["method"] == "POST" and part in r["path"]]
def deletes(w): return [r["path"].rsplit("/", 2)[1:] for r in w if r["method"] == "DELETE"]
def marks(w): return sorted((r["body"]["student_profile_id"], r["body"]["schedule_lesson_id"], r["body"]["grade_origins"][0]["grade_origin"]) for r in posts(w, "/marks"))


# название, шаги, проверка записей (w — все запросы на запись, log — все запросы), настройки сервера
CASES = [
    ("оценка, повторный клик, Н, отмена",
     [FIRST, "see Тема: Тема урока 9001", "shot урок", "tap student=61004 grade=5", "see 5 Ученик 61-04 — готово", "click ↩︎ Отменить",
      "see удалено", "tap kind=absence student=61007", "see Н Ученик 61-07 — готово", "see Н · Ученик 61-07", "tap kind=absence student=61007", "see удалено: Н", "gone Н · Ученик 61-07"],
     lambda w, log: marks(w) == [(61004, 9001, "5")] and deletes(w) == [["marks", "810004"], ["attendances", "710007"]]
     and [r["body"]["absence_reason_id"] for r in posts(w, "/lessons/9001/absences")] == [1], {}),
    ("оценка нескольким: без отсутствующих и болеющих",
     [FIRST, "click Оценка нескольким", "tap grade=4 expKey=les0", "click Все, кто на уроке", "tap student=61010 expKey=les0", "shot нескольким",
      "click Поставить 4 (22)", "see оценка 4: 22 ученика — готово"],
     lambda w, log: marks(w) == [(61000 + n, 9001, "4") for n in range(1, 26) if n not in (3, 5, 10)] and len(w) == 22, {}),
    ("перекличка: болеющий отмечен заранее",
     [FIRST, "click 📋 Перекличка", "see Н · Ученик 61-05", "tap student=61008 expKey=les0", "click Отправить Н (2)", "see готово"],
     lambda w, log: sorted(r["body"]["student_profile_id"] for r in posts(w, "/lessons/9001/absences")) == [61005, 61008] and len(w) == 2, {}),
    ("«без д/з» для урока", [FIRST, "click Без д/з", "see без д/з Труд (технология) · 7А — готово"],
     lambda w, log: [(r["body"]["group_id"]) for r in posts(w, "/homework_absences")] == [501] and len(w) == 1, {}),
    ("КТП: без «Да» ничего не пишется",
     ["click КТП", "see 1 из 3", "click Обновить все", "see Изменить 1 КТП", "shot ктп-вопрос", "click Нет", "see Обновить все", "click ▸ В порядке", "see 9В"],
     lambda w, log: w == [], {}),
    ("КТП: сбой пересчёта виден, повтор проходит",
     ["click КТП", "click Обновить все", "click Да", "see не прошло 1", "see пересчёт", "shot ктп-сбой", "tap ask=ktp-301", "click Да, обновить", "see ✅ обновлён",
      "see Все КТП в порядке: 3", "shot ктп-готово"],
     lambda w, log: [r["path"] for r in w if r["path"].startswith(P)] == [f"{P}/301/recalc", f"{P}/301/finish", f"{P}/301"] * 2, {}),
    ("«без д/з» вперёд: всем",
     ["click Без д/з вперёд", "see Проставить всем", "shot дз", "click Проставить всем", "click Да", "see стоит на всех уроках", "see готово 2 из 2", "shot дз-готово"],
     lambda w, log: {r["body"]["group_id"] for r in w} == {501, 502} and len(w) == 6 and len({(r["body"]["group_id"], r["body"]["date"]) for r in w}) == 6, {}),
    ("«без д/з» вперёд: стоп после первой группы",
     ["click Без д/з вперёд", "click Проставить всем", "click Да", "see 1 из 2", "click Стоп", "see остановлено"],
     lambda w, log: len({r["body"]["group_id"] for r in w}) == 1 and len(w) == 3, {"delay": 150}),
    ("другой день: оценка идёт в урок того дня",
     ["see 7 уроков", "click ‹", "see Открыт другой день", FIRST, "shot вчера", "tap student=61004 grade=5", "see готово", "click Сегодня", "see 7 уроков"],
     lambda w, log: marks(w) == [(61004, 9001, "5")] and {r["query"]["from"] for r in log[:log.index(w[0])][-3:] if "from" in r["query"]} == {YESTERDAY}, {}),
    ("сдвоенный урок не первым в дне: пишет в выбранный",
     ["click 09:30–11:15", "tap lessonIdx=1", "tap student=62004 grade=5", "see готово", "shot сдвоенный", "tap lessonIdx=2", "tap student=62006 grade=3", "see 3 Ученик 62-06 — готово",
      "tap lessonIdx=1", "click 📋 Перекличка", "see урок 1-й", "tap student=62009", "click Отправить Н (2)", "see перекличка: 2 уч. — готово"],
     lambda w, log: marks(w) == [(62004, 9003, "5"), (62006, 9005, "3")] and len(posts(w, "/lessons/9003/absences")) == 2, {"double": True}),
    ("вход не принят", ["see Нужен вход в МЭШ", "see Взять вход", "shot вход", "click КТП", "see Взять вход"], lambda w, log: w == [], {"token": "chuzhoy"}),
    ("нет связи", ["see нет связи с МЭШ", "see Уроки не загрузились", "click Обновить", "see нет связи с МЭШ"], lambda w, log: w == [] and log == [], {"down": True}),
]


def run(case):
    title, steps, good, opts = case
    server = mm.Mock(delay=opts.get("delay", 0))
    server.double = opts.get("double", False)
    if opts.get("down"):
        server.server_close()
    else:
        threading.Thread(target=server.serve_forever, daemon=True).start()
    with tempfile.TemporaryDirectory() as home:
        env = {"HOME": home, "CFFIXED_USER_HOME": home, "PATH": "/usr/bin:/bin", "LANG": "ru_RU.UTF-8", "TZ": "Europe/Moscow",
               "MESH_BASE_URL": server.url if not opts.get("down") else f"http://127.0.0.1:{server.server_address[1]}",
               "MESH_TOKEN": opts.get("token", mm.TOKEN), "MESH_PROFILE_ID": mm.PROFILE,
               "PULT_SCRIPT": "\n".join(steps), "PULT_SHOTS": SHOTS}
        try:
            p = subprocess.run([os.path.join(ROOT, "build/test/MeshPult.app/Contents/MacOS/MeshPult"), "--pin"],
                               env=env, capture_output=True, text=True, timeout=60)
            out = p.stdout.strip() if p.returncode == 0 else f"код {p.returncode}: {p.stdout.strip()} {p.stderr.strip()[-600:]}"
        except subprocess.TimeoutExpired:
            out = "не закончил за минуту"
    if not opts.get("down"):
        server.shutdown()
        server.server_close()
    if out != "OK":
        return title, out
    writes = [r for r in server.log if r["method"] != "GET"]
    return title, "" if good(writes, server.log) else f"записи не те ({len(writes)}): " + "; ".join(
        f"{r['method']} {r['path'][-50:]} {str(r['body'])[:120]}" for r in writes[:8])


if __name__ == "__main__":
    subprocess.run([os.path.join(ROOT, "tests/build_test.sh")], check=True)
    with ThreadPoolExecutor(4) as pool:
        results = list(pool.map(run, CASES))
    for title, problem in results:
        print(("верно  " if not problem else "ОШИБКА ") + title + (f"\n    {problem[:1500]}" if problem else ""))
    bad = sum(1 for r in results if r[1])
    print(f"\nпроверок: {len(results)}, прошло: {len(results) - bad}, нет: {bad}")
    sys.exit(1 if bad else 0)
