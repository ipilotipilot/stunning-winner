"""Нулевая ветка: однопользовательская терминальная RPG. Python 3.8+."""
import argparse
import json
import tempfile
from dataclasses import asdict, dataclass, field
from pathlib import Path


TITLE = "НУЛЕВАЯ ВЕТКА"
ROLES = ("Механик", "Вагоновожатый", "Радист")
STOPS = {
    "1": ("Насосная", "Вода стучит в крышки люков. На крыше машут керосиновой лампой.",
          (0, 2, 1), 5, "Анна, наладчица", "насосы"),
    "2": ("Литейный двор", "Между цехами плывут деревянные модели отливок. Над водой белеет китель мастера.",
          (1, 0, 3), 6, "Тимур, литейщик", "маховик"),
    "3": ("Башня связи", "На старой частоте кто-то считает ступени. Голос всё ближе к антенне.",
          (2, 0, 2), 5, "Лида, телефонистка", "связь"),
}
FINAL = ("Маяк", "За последней стрелкой вода уже выше настила.", (2, 3, 0), 7)
SIGNS = ("Зелёный огонёк: вода отступила", "Рябь ползёт поперёк пути",
         "Гребень закрывает головки рельсов", "На перегон выкатывается чёрная волна")
SCENES = {
    "1": ("Анна стискивает рукоять переносной помпы. «Одно место в сухом отсеке. Я или машина?»",
          "Взять Анну. Она приведёт насосную бригаду к Маяку.",
          "Оставить помпу на линии и наладить питание. На пульте загорится отметка «насосы».",
          "Анна забирается в кабину. Из кармана у неё капает машинное масло.",
          "Из трубы на пустую площадь бьёт первый фонтан. Анна остаётся следить за мотором."),
    "2": ("Тимур держит стропу. На крюке висит чугунный маховик. «Либо он, либо я. Больше пол не выдержит».",
          "Забрать мастера. Он знает людей в каждую смену.",
          "Доставить маховик к распределителю. На пульте появится отметка «маховик».",
          "Тимур пролезает в люк. В кабине пахнет горячей формовочной землёй.",
          "Кран опускает маховик на платформу. Тимур поднимает руку, пока тамбур не скрывается за углом."),
    "3": ("Лида сидит у коммутатора на двадцать восьмой ступеньке. Двадцать седьмую уже не видно.",
          "Эвакуировать Лиду. Она помнит номера всех диспетчерских.",
          "Натянуть полевой провод. На пульте появится отметка «связь».",
          "Лида садится у окна, а пальцы по привычке набирают номера прямо на стекле.",
          "На обратном пути из репродуктора доносится: «Слышу вас, нулевой»."),
}


@dataclass
class Driver:
    role: str
    hull: int
    maximum: int
    stock: int
    crew: list = field(default_factory=list)
    lines: list = field(default_factory=list)
    visited: list = field(default_factory=list)
    upgrade: str = ""

    def status(self):
        names = ", ".join(STOPS[k][4] for k in self.crew) or "никого"
        lines = ", ".join(STOPS[k][5] for k in self.lines) or "нет"
        return (f"{self.role} | Корпус: {self.hull}/{self.maximum} | Заряды: {self.stock}/5\n"
                f"В кабине: {names}. Подключено: {lines}. "
                f"Модернизация: {self.upgrade or 'нет'}.")

    def charge(self, n):
        self.stock = min(5, self.stock + n)


def new_driver(role):
    maximum = 12 if role == "Механик" else 10
    return Driver(role, maximum, maximum, 4 if role == "Радист" else 2)


class Leave(Exception):
    """Normal cancellation, not a game failure."""


def choose(prompt, options, driver=None):
    """Options map stable input keys to labels. Errors never consume a turn."""
    print("\n" + prompt)
    for key, label in options.items():
        print(f"  {key}. {label}")
    while True:
        command = input("> ").strip().casefold()
        if command in ("q", "quit", "выход"):
            raise Leave()
        if command in ("?", "помощь", "help"):
            print("Введи номер из меню и нажми Enter. «статус» показывает вагон; «выход» завершает игру.")
        elif command in ("статус", "status"):
            print(driver.status() if driver else "Сменная карточка ещё не открыта.")
        elif command in options:
            return command
        else:
            print("Нет такого варианта. Доступно: " + ", ".join(options) + ". Справка: ?")


def move(driver, threat, action):
    """Apply one action and return progress; None means no turn spent."""
    if action == "1":
        step = 2 + int(driver.upgrade == "Редуктор")
        damage = max(0, threat - int(driver.role == "Вагоновожатый"))
    elif action == "2":
        step, damage = 1, 0
        if threat == 0:
            driver.charge(1)
    elif action == "3" and driver.stock:
        driver.stock -= 1
        step, damage = 3 + int(driver.role == "Радист"), 0
    elif action == "4" and driver.stock and driver.hull < driver.maximum:
        driver.stock -= 1
        driver.hull = min(driver.maximum, driver.hull + (5 if driver.role == "Механик" else 3))
        step, damage = 0, 0
    else:
        return None
    driver.hull = max(0, driver.hull - damage)
    return step


def ride(driver, stop):
    name, intro, cycle, target = stop[:4]
    print(f"\n== Перегон: {name} ==\n{intro}")
    distance, turn = 0, 0
    dry_turns = target - 2
    print(f"Запас времени до течи (в ходах): {dry_turns}. Затем корпус теряет ещё 1 за каждый ход.")
    while distance < target and driver.hull:
        threat = cycle[turn % len(cycle)]
        damage = max(0, threat - int(driver.role == "Вагоновожатый"))
        pace = 2 + int(driver.upgrade == "Редуктор")
        leak = int(turn >= dry_turns)
        options = {
            "1": f"Дать тягу: +{pace} пути, урон от волны {damage}",
            "2": "Тихий ход: +1 пути, без удара волны" + (", +1 заряд (до 5)" if not threat else ""),
        }
        if driver.stock:
            options["3"] = f"Импульс: +{3 + int(driver.role == 'Радист')} пути без удара волны, −1 заряд"
            if driver.hull < driver.maximum:
                options["4"] = f"Полевой ремонт: до +{5 if driver.role == 'Механик' else 3} корпуса, −1 заряд; вагон стоит"
        clock = "Течь: −1 корпуса в конце хода!" if leak else f"Ходов до течи: {dry_turns - turn}"
        action = choose(f"{SIGNS[threat]}. {clock}\nПуть {distance}/{target} · корпус {driver.hull}/{driver.maximum} · заряды {driver.stock}/5",
                        options, driver)
        distance += move(driver, threat, action)
        driver.hull = max(0, driver.hull - leak)
        turn += 1
    if not driver.hull:
        print("\nФИНАЛ: Последний огонёк\nКолёса встали. Ты успеваешь пустить красную ракету. С крыш отвечает фонарь.")
        return False
    print(f"Прибытие: {name}.")
    return True


def station(driver, key):
    scene, person, machine, first, second = SCENES[key]
    answer = choose(scene, {"1": person, "2": machine}, driver)
    (driver.crew if answer == "1" else driver.lines).append(key)
    driver.visited.append(key)
    print(first if answer == "1" else second)
    print("В ящике дежурного найдена запасная ячейка (+1 заряд, максимум 5).")
    driver.charge(1)
    if len(driver.visited) == 1:
        upgrade = choose("Первый рейс закрыт. В депо тебе выделяют одно улучшение:",
                         {"1": "Редуктор: постоянная прибавка +1 к ходу на тяге",
                          "2": "Бронелист: +3 к максимальной и текущей прочности"}, driver)
        driver.upgrade = "Редуктор" if upgrade == "1" else "Бронелист"
        if upgrade == "2":
            driver.maximum += 3
            driver.hull += 3
        print("Установлено: " + driver.upgrade + ".")


def ending(driver):
    options = {"1": "Подать ток на рельсы. Вывести наружу состав с людьми.",
               "2": "Отдать ток району. Захлопнуть водяные ворота."}
    if driver.crew and driver.lines:
        options["3"] = "Разделить запуск: пассажир примет пост, подключённая линия удержит нагрузку."
    result = choose("Маяк. Под стёклами пульта дрожат две стрелки. До отключения остаётся один пуск.", options, driver)
    names = " и ".join(STOPS[k][4].split(",")[0] for k in driver.crew)
    modules = ", ".join(STOPS[k][5] for k in driver.lines)
    if result == "3":
        print(f"ФИНАЛ: Две зелёные\nУ первого пульта {names}. На втором горит «{modules}». "
              "Ворота сходятся, пока последний вагон проходит над ними. Впервые за ночь диспетчер ставит две зелёные.")
    elif result == "1":
        print("ФИНАЛ: Первый утренний\nВагон выходит из-под воды на сухую насыпь. Первым билетом нового дня оказывается промокший талон.")
        if names:
            print(f"На перекличке у Маяка отзывается: {names}.")
        else:
            print("С дежурных платформ подбирают людей. Заводская смена встречает их у костра.")
    else:
        print("ФИНАЛ: Сухая черта\nВорота отсекают воду. На нижней улице мелом обводят полоску ила: выше она уже не поднимется.")
        if modules:
            print("На новом щите сохранят подпись: " + modules + ".")
    print("\nСменная карточка:\n" + driver.status())


def valid(driver):
    # At the depot an upgrade exists exactly when the first stop was completed.
    if driver.role not in ROLES or driver.upgrade not in ("", "Редуктор", "Бронелист"):
        return False
    if not all(type(v) is int for v in (driver.hull, driver.maximum, driver.stock)):
        return False
    if driver.maximum != new_driver(driver.role).maximum + (3 if driver.upgrade == "Бронелист" else 0):
        return False
    if not (0 < driver.hull <= driver.maximum and 0 <= driver.stock <= 5):
        return False
    for route in (driver.visited, driver.crew, driver.lines):
        if not isinstance(route, list) or not all(isinstance(k, str) and k in STOPS for k in route):
            return False
    assignments = driver.crew + driver.lines
    return (len(driver.visited) <= 2 and len(set(driver.visited)) == len(driver.visited)
            and sorted(assignments) == sorted(driver.visited) and bool(driver.upgrade) == bool(driver.visited))


def save(driver, path):
    payload = json.dumps({"version": 1, "driver": asdict(driver)}, ensure_ascii=False, indent=2)
    temp = None
    try:
        # Same directory: replacing leaves the previous complete save intact on failure.
        with tempfile.NamedTemporaryFile("w", dir=path.parent, encoding="utf-8", delete=False) as handle:
            temp = Path(handle.name)
            handle.write(payload)
        temp.replace(path)
        print("Смена записана: " + str(path))
    except OSError:
        print("Не удалось записать смену. Проверь доступ к папке. Игра продолжается.")
    finally:
        if temp is not None:
            try:
                temp.unlink(missing_ok=True)
            except OSError:
                pass


def load_driver(path):
    try:
        with path.open(encoding="utf-8") as handle:
            raw = handle.read(8193)
        if len(raw) > 8192:
            raise ValueError()
        data = json.loads(raw)
        if not isinstance(data, dict) or type(data.get("version")) is not int or data["version"] != 1:
            raise ValueError()
        d = Driver(**data["driver"])
        if not valid(d):
            raise ValueError()
        return d
    except FileNotFoundError:
        print("Сохранённой смены пока нет.")
    except (OSError, ValueError, TypeError, KeyError, RecursionError):
        print("Сменная карточка не читается. Можно начать новую игру.")
    return None


def play(path):
    print(TITLE + "\nТрамвайное депо № 0 • 04:17\n«Нулевой, ответь. Вода уже на третьей ступеньке».")
    while True:
        start = choose("Сменная книга", {"1": "Новая смена", "2": "Продолжить сохранённую", "3": "Выход"})
        if start == "3":
            raise Leave()
        if start == "2":
            driver = load_driver(path)
            if driver is not None:
                break
        else:
            role = choose("Чей жетон ты снимаешь с крючка?", {
                "1": "Механик: 12 корпуса, полевой ремонт восстанавливает 5",
                "2": "Вагоновожатый: получает на 1 урон меньше при езде на тяге",
                "3": "Радист: 4 стартовых заряда, импульс продвигает на 4 вместо 3"})
            driver = new_driver(ROLES[int(role) - 1])
            break
    print("\nДо большой воды хватит времени на два выезда из депо. Для рейса на Маяк нужен хотя бы один.")
    while True:
        print("\nДЕПО • " + driver.status())
        options = {}
        if len(driver.visited) < 2:
            options.update({k: v[0] for k, v in STOPS.items() if k not in driver.visited})
        if driver.visited:
            options["4"] = "Последний рейс: Маяк (без возвращения)"
        options["5"] = "Записать смену в файл и остаться в депо"
        options["6"] = "Выйти из игры (без новой записи)"
        dest = choose("Куда перевести стрелку?", options, driver)
        if dest == "6":
            raise Leave()
        if dest == "5":
            save(driver, path)
        elif dest == "4":
            if ride(driver, FINAL):
                ending(driver)
            return
        elif ride(driver, STOPS[dest]):
            station(driver, dest)
        else:
            return


def main():
    parser = argparse.ArgumentParser(description="Нулевая ветка • текстовая RPG")
    parser.add_argument("--save-file", type=Path, default=Path("zero_line_save.json"),
                        help="путь к файлу сохранения (по умолчанию в текущей папке)")
    try:
        play(parser.parse_args().save_file)
    except (Leave, KeyboardInterrupt, EOFError):
        print("\nСмена закрыта. До сигнала, нулевой.")


if __name__ == "__main__":
    main()
