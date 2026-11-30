import datetime as dt
import pathlib
import sqlite3
import subprocess
import tempfile
import time

PACKAGE = "com.caloriefit.app"
DEVICE_DB = "databases/calorie_counter_local.db"

def adb(*args, data=None):
    return subprocess.check_output(["adb", *args], input=data)

def tap(x, y):
    adb("shell", "input", "tap", str(x), str(y))
    time.sleep(2)

def back():
    adb("shell", "input", "keyevent", "4")
    time.sleep(1)

def stop():
    adb("shell", "am", "force-stop", PACKAGE)

def start():
    adb("shell", "am", "start", "-W", "-n", activity)
    time.sleep(5)

def store_file(path, content):
    adb("shell", "-T", f"run-as {PACKAGE} sh -c 'cat > {path}'", data=content)

def seed(language):
    today = dt.date.fromisoformat(adb("shell", "date", "+%F").decode().strip())
    now = dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)
    foods = {
        "en": ("Berry oats and yogurt", "Chicken and rice bowl", "Apple slices", "Roasted vegetables"),
        "fr": ("Avoine, fruits rouges et yaourt", "Bol de poulet et riz", "Tranches de pomme", "Légumes rôtis"),
    }[language]
    with tempfile.TemporaryDirectory() as scratch:
        path = pathlib.Path(scratch) / "diary.db"
        path.write_bytes(adb("exec-out", "run-as", PACKAGE, "cat", DEVICE_DB))
        for suffix in ("-wal", "-shm"):
            try:
                sidecar = adb("exec-out", "run-as", PACKAGE, "cat", DEVICE_DB + suffix)
                (path.parent / (path.name + suffix)).write_bytes(sidecar)
            except subprocess.CalledProcessError:
                pass
        connection = sqlite3.connect(path)
        with connection:
            connection.execute("DELETE FROM log_entries")
            connection.execute("DELETE FROM weight_logs")
            connection.execute("DELETE FROM fasting_sessions")
            connection.execute("DELETE FROM foods WHERE is_system=0")
            connection.executemany(
                "INSERT INTO foods(name, calories, protein, carbs, fat) VALUES (?,?,?,?,?)",
                [(foods[0], 112, 5, 14, 4), (foods[1], 144, 11, 17, 4),
                 (foods[2], 52, 0.3, 14, 0.2), (foods[3], 87, 3, 12, 3)],
            )
            for offset in range(7):
                date = (today - dt.timedelta(days=offset)).isoformat()
                meals = [
                    ("Breakfast", "08:15", foods[0], 420 + offset * 10, 24, 50, 13),
                    ("Lunch", "12:35", foods[1], 560 + offset * 15, 36, 60, 18),
                    ("Snack", "15:20", foods[2], 80, 0, 20, 0),
                ]
                if offset:
                    meals.append(("Dinner", "19:10", foods[3], 570 + (offset % 3) * 70, 34, 56, 23))
                for meal, time_of_day, name, kcal, protein, carbs, fat in meals:
                    connection.execute(
                        """INSERT INTO log_entries
                             (date,time,label,entry_type,grams,base_amount,manual_name,
                              manual_kcal,manual_protein,manual_carbs,manual_fat)
                             VALUES (?,?,?,'manual',1,1,?,?,?,?,?)""",
                        (date, time_of_day, meal, name, kcal, protein, carbs, fat),
                    )
                connection.execute(
                    "INSERT INTO weight_logs(date,weight,created_at) VALUES (?,?,?)",
                    (date, 72.4 + offset * 0.13, date + "T07:30:00"),
                )
            connection.execute(
                "INSERT INTO fasting_sessions(protocol,target_hours,start_time) VALUES (?, ?, ?)",
                ("16:8", 16, (now - dt.timedelta(hours=10, minutes=12)).isoformat()),
            )
        connection.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        connection.close()
        for suffix in ("-wal", "-shm"):
            adb("shell", "run-as", PACKAGE, "rm", "-f", DEVICE_DB + suffix)
        store_file(DEVICE_DB, path.read_bytes())

def capture(folder, name):
    data = adb("exec-out", "screencap", "-p")
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError("Invalid Android screenshot")
    (folder / f"{name}.png").write_bytes(data)

adb("shell", "wm", "size", "1080x1920")
adb("shell", "wm", "density", "400")
adb("install", "build/app/outputs/flutter-apk/app-debug.apk")
activity = adb("shell", "cmd", "package", "resolve-activity", "--brief", PACKAGE).decode().strip().splitlines()[-1]
if not activity.startswith(PACKAGE + "/"):
    raise ValueError(activity)
for language, locale in [("en", "en-US"), ("fr", "fr-FR")]:
    folder = pathlib.Path("captures") / locale
    folder.mkdir(parents=True, exist_ok=True)
    adb("shell", "pm", "clear", PACKAGE)
    adb("shell", "run-as", PACKAGE, "mkdir", "-p", "shared_prefs")
    preferences = (f'<map><string name="flutter.app_language_code">{language}</string>'
                   '<boolean name="flutter.onboarding_wizard_completed" value="true" /></map>')
    store_file("shared_prefs/FlutterSharedPreferences.xml", preferences.encode())
    start()
    stop()
    seed(language)
    start()
    capture(folder, "01-diary")
    tap(185, 300)
    back()
    capture(folder, "02-food-search")
    back()
    tap(405, 1755)
    capture(folder, "03-fasting")
    tap(675, 1755)
    capture(folder, "04-analytics")
    tap(135, 1755)
    adb("shell", "input", "swipe", "520", "1450", "520", "675", "420")
    time.sleep(2)
    capture(folder, "05-meal-log")
