# Сетевой функционал uv и способы его ограничения

Справочник для подготовки корпоративной сборки: какие команды uv обращаются к каким хостам, чем это
ограничивается и где это лежит в исходниках. Оригинал — uv 0.13.12 (коммит `d2f866726`) в сборке без
`self-update`; сделанные правки отмечены в тексте. Описание сборки — в `build.md`.

В колонке «Как ограничить» — способы оригинальной uv, в колонке «Сделано в сборке» — что уже внесено
в код корпоративной сборки. В колонке «Проверка»: `прокси` — обращения подтверждены прогоном команды
через заглушку-прокси (скрипт в конце); `код` — следует из исходников и `--help`, команда не
запускалась.

Телеметрии, проверки обновлений и отправки отчётов о сбоях в uv нет.

Что уже изменено относительно оригинала — колонка «Сделано в сборке» сводной таблицы и раздел
«Изменения корпоративной сборки».

## Сводная таблица

| Функционал и команды                                                                                                                                                                                                | Хосты по умолчанию                                                                                                                             | Как ограничить                                                                                                                                | Сделано в сборке                                                                                                                                                                                  | Проверка                          |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------- |
| **Индекс пакетов**: `add`, `remove`, `sync`, `lock`, `run`, `tree`, `export`, `version`, `build`, `check`, `workspace metadata`, `tool run/install/upgrade`, `pip compile/install/sync`, `pip list/tree --outdated` | `pypi.org/simple` (метаданные), `files.pythonhosted.org` (файлы)                                                                               | `--default-index`, `--index`, `--no-index`, `--find-links`, `--offline`; в конфигурации `[[index]]` с `default = true`, `no-index`, `offline` | Не сделано; открытый вопрос 1                                                                                                                                                                     | прокси                            |
| **Загрузка Python**: `python install`, `python upgrade`; автоматически любая команда, которой не хватило интерпретатора (`venv`, `run`, `sync`, `init`)                                                             | `releases.astral.sh`, при сбое `github.com/astral-sh/python-build-standalone`; PyPy — `downloads.python.org`, GraalPy и Pyodide — `github.com` | `python-downloads = "never"` или `"manual"`, `--no-python-downloads`; зеркала `python-install-mirror`, `UV_ASTRAL_MIRROR_URL`                 | **Загрузка запрещена правкой кода.** Флаги, переменные окружения и конфигурация её не включают. Системный интерпретатор выбирается перед управляемым. Подробно — «Изменения корпоративной сборки» | прокси (CPython), код (остальные) |
| **`format`, `check`**                                                                                                                                                                                               | `releases.astral.sh`, при сбое `raw.githubusercontent.com` и `github.com` (манифест версий и архивы `ruff`, `ty`)                              | переменные `RUFF`, `TY` (путь к бинарнику), `UV_ASTRAL_MIRROR_URL`                                                                            | Не сделано; открытый вопрос 2                                                                                                                                                                     | прокси (манифест), код (архивы)   |
| **`audit`, `tool audit`**                                                                                                                                                                                           | `api.osv.dev`                                                                                                                                  | `--service-url`; `--offline` даёт ошибку                                                                                                      | **Отключены:** `error: Auditing is not allowed in this build`, обращения в сеть нет                                                                                                               | прокси                            |
| **Проверка на малварь** при `sync` и других командах установки; по умолчанию выключена                                                                                                                              | `api.osv.dev`                                                                                                                                  | не включать `audit.malware-check` и `UV_MALWARE_CHECK`; адрес — `audit.malware-check-url`, `UV_MALWARE_CHECK_URL`                             | **Отключена:** не запускается, даже если её включить                                                                                                                                              | прокси                            |
| **`publish`**                                                                                                                                                                                                       | `upload.pypi.org`                                                                                                                              | `--publish-url`, `UV_PUBLISH_URL`, `--index`, `--trusted-publishing never`, `--no-attestations`                                               | Не сделано; открытый вопрос 2                                                                                                                                                                     | код                               |
| **`self update`**                                                                                                                                                                                                   | `releases.astral.sh`, `github.com`                                                                                                             | настройки нет, только сборка без Cargo-фичи `self-update`                                                                                     | **Выключен:** фича `self-update` не собирается (`build.md`)                                                                                                                                       | прокси                            |
| **Git-зависимости** в любой команде разрешения зависимостей                                                                                                                                                         | системный `git`, хост из зависимости; для репозиториев на GitHub — `api.github.com`                                                            | `UV_NO_GITHUB_FAST_PATH` отключает GitHub API; настройки, запрещающей git-зависимости, нет                                                    | Не сделано                                                                                                                                                                                        | код                               |
| **Прямые адреса**: `pkg @ https://…`, `uv run https://gist.github.com/…`                                                                                                                                            | любой хост из требования; для gist — `api.github.com`                                                                                          | общего ограничения нет                                                                                                                        | Не сделано                                                                                                                                                                                        | код                               |

## Изменения корпоративной сборки

Состояние: изменения 1 и 2 закоммичены в ветке `rebuild` поверх `d2f866726`: тесты отдельным
коммитом, код и документы — следующим. Изменение 3 добавлено позже. Здесь три независимых изменения
поведения; файлы ниже перечислены по смыслу изменения.

### 1. Загрузка Python запрещена

**Смысл.** Пользователь без прав администратора не должен иметь возможности установить интерпретатор
из стороннего источника. Сделано запретом, а не умолчанием: умолчание снимает любой
`pyproject.toml`.

| Ситуация                                                                                                     | В оригинале                 | В корпоративной сборке                                                                                         |
| ------------------------------------------------------------------------------------------------------------ | --------------------------- | -------------------------------------------------------------------------------------------------------------- |
| Нужного интерпретатора нет: `venv`, `run --python`, `uvx`, `tool`, `build`                                   | uv скачивает его сам        | ошибка `No interpreter found …` с подсказкой `… but Python downloads are set to 'never'`, обращения в сеть нет |
| `python install`, `python upgrade`                                                                           | качают и устанавливают      | `Python downloads are not allowed (…)`, обращения в сеть нет                                                   |
| `python list`                                                                                                | показывает доступные версии | только установленные; список загрузок — с `--only-downloads`                                                   |
| `--allow-python-downloads`, `UV_PYTHON_DOWNLOADS=automatic`, `python-downloads = "automatic"` в конфигурации | включают загрузку           | не действуют, ошибкой не являются                                                                              |
| `sync` и `run` без `--python`, версии из `.python-version` нет                                               | скачивается нужная версия   | берётся лучший установленный интерпретатор под `requires-python`, без ошибки и без предупреждения              |

**Как сделано.** Настройка `python-downloads` принудительно получает значение `never` в единственной
точке, через которую её получают все команды (`crates/uv-cli/src/settings.rs:160`). Проверка флагов
и значений сохранена: конфликт `--allow-python-downloads` с `--no-python-downloads` и неверное
`UV_PYTHON_DOWNLOADS` дают ту же ошибку, что и в оригинале. Тестовых переменных, снимающих запрет, в
бинарнике нет.

**Последствия и остатки.**

- Подсказка про `'never'` теперь приоритетнее подсказок про offline-режим и предпочтение
  `only-system`.
- Текст отказа в `python install` советует перейти на `python-downloads = "manual"`. В этой сборке
  это не поможет. Текст не менялся, чтобы не расширять правку.
- Единственный сетевой путь, связанный с Python, который остался: явный `http(s)`-адрес в
  `python-downloads-json-url`. По нему скачивается небольшой JSON со списком сборок, интерпретатор
  не устанавливается. Закрывается на этапе списка хостов в HTTP-клиенте.
- Обучение PGO не может скачать учебные Python. Их кладут в каталог корпуса заранее, процедура в
  `build.md`. Профиль, обученный до этих правок, не подойдёт: изменился набор фич, а хеш крейта
  входит в имена функций. Это следует из правила 1 `build.md`, отдельно не измерялось.

**Тесты.**

- Тесты, которым нужна реальная загрузка, выключены: фича `test-python-managed` убрана из
  `test-defaults`. Три теста, качавшие Python без этой метки, получили её. Тесты остались в
  репозитории и собираются с `--features test-python-managed`, но пройти в этой сборке не могут.
- Снимки под новое поведение обновлены в `python_list.rs` и `tool_run.rs`; адреса загрузки в
  листинге проверяются с `--only-downloads`.
- Новый модуль `crates/uv/tests/python/python_downloads.rs` проверяет, что запрет не снимается
  флагом, переменной окружения и конфигурацией.

**Файлы:** `crates/uv-cli/src/settings.rs`, `crates/uv/Cargo.toml`,
`crates/uv/tests/python/python_downloads.rs`, `crates/uv/tests/python/main.rs`,
`crates/uv/tests/python/python_list.rs`, `crates/uv/tests/it/network.rs`,
`crates/uv/tests/tool/tool_run.rs`; строки в `pip_install.rs`, `python_pin.rs`, `show_settings.rs`.

### 2. Системный Python первым

**Смысл.** Ставить интерпретатор имеет право только администратор, поэтому uv должен в первую
очередь брать Python, установленный в системе. Управляемые интерпретаторы в каталоге пользователя
могли остаться от официальной uv, которая скачивала их из сети.

**Что изменилось.** Умолчание `python-preference` — `system` вместо `managed`.

| Ситуация                                                    | В оригинале                                 | В корпоративной сборке                                           |
| ----------------------------------------------------------- | ------------------------------------------- | ---------------------------------------------------------------- |
| Есть системный и управляемый интерпретатор одной версии     | выбирается управляемый                      | выбирается системный                                             |
| Есть только управляемый                                     | выбирается управляемый                      | выбирается управляемый, как запасной вариант                     |
| `uv run` вне проекта, `.venv` создан из управляемого Python | используется `.venv`                        | `.venv` игнорируется, запускается системный Python без окружения |
| Сообщение `No interpreter found …`                          | «… in managed installations or search path» | «… in search path or managed installations»                      |
| `--show-settings`                                           | `python_preference: Managed`                | `python_preference: System`                                      |

**Что важно знать.**

- Настройка остаётся настраиваемой: `--python-preference`, `UV_PYTHON_PREFERENCE`,
  `python-preference` в конфигурации, `--managed-python` и `--no-managed-python` работают как
  раньше. На сеть она не влияет.
- Выбрано `system`, а не `only-system`: `only-system` отключил бы и интерпретаторы, которые
  администратор разложил в каталог uv вручную.
- После перехода на эту сборку окружения, созданные из управляемого Python, нужно один раз
  пересоздать: `uv venv --clear`. Внутри проекта существующее `.venv` используется как раньше.
- Тексты справки `--help`, метаданные настроек в `crates/uv-settings/src/settings.rs` и страницы
  `docs/` описывают умолчания оригинала и не менялись.

**Тесты.** Снимки выбора интерпретатора обновлены в `venv.rs`, `run.rs`, `pip_install.rs`,
`show_settings.rs`. В harness добавлены фразы для сообщений об ошибке с новым порядком источников
(`crates/uv-test/src/lib.rs`); буквальные фразы обновлены в `python_find.rs` и `python_pin.rs`.

**Файлы:** `crates/uv-python-types/src/request.rs`, `crates/uv-test/src/lib.rs`,
`crates/uv/tests/python/venv.rs`, `crates/uv/tests/python/python_find.rs`,
`crates/uv/tests/project/run.rs`; строки в `pip_install.rs`, `python_pin.rs`, `show_settings.rs`.

### 3. Аудит уязвимостей и проверка на малварь отключены

**Смысл.** `uv audit` и `uv tool audit` отправляют имена и версии пакетов из `uv.lock` на службу
уязвимостей, по умолчанию `api.osv.dev`. Проверка на малварь шлёт туда же список пакетов перед
установкой. Для конечного пользователя это передача сведений о проектах наружу, поэтому функционал
отключён целиком.

| Ситуация                                                                                                             | В оригинале                                                               | В корпоративной сборке                                                                    |
| -------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `uv audit`, `uv tool audit`                                                                                          | отправляют список пакетов на службу уязвимостей                           | `error: Auditing is not allowed in this build`, код 2. Проект и инструменты не читаются   |
| `uv audit --offline`, `UV_OFFLINE=1`                                                                                 | ошибка про отсутствие сети                                                | тот же отказ: запрет проверяется раньше, чем offline-режим                                |
| `--service-url <адрес>`                                                                                              | адрес службы уязвимостей                                                  | значение проверяется, но не используется                                                  |
| Проверка на малварь включена: `UV_MALWARE_CHECK=1`, `audit.malware-check = true`, `--preview-features malware-check` | список пакетов уходит в OSV, при ошибке службы `sync` завершается ошибкой | проверка не запускается, `sync` проходит как при выключенной проверке, без предупреждения |
| `UV_MALWARE_CHECK_URL`, `audit.malware-check-url`                                                                    | адрес службы проверки                                                     | значения проверяются, но не используются                                                  |

**Как сделано.**

- Обе команды аудита отказывают первой строкой, до чтения проекта, обновления `uv.lock` и списка
  инструментов: `crates/uv-project-commands/src/audit.rs:65`,
  `crates/uv-tool-commands/src/audit.rs:49`. Код выхода 2, как у существующего отказа в
  offline-режиме.
- Проверка на малварь получает `enabled = false` в единственной точке, где вычисляется её настройка
  (`crates/uv-settings/src/settings.rs:3135`). Все команды установки берут значение оттуда и выходят
  из проверки, не доходя до сети.

**Что важно знать.**

- `uv audit` в оригинале кроме OSV запрашивает в индексе статусы проектов (archived, deprecated,
  quarantined). Отказ закрывает и этот запрос.
- Включение проверки на малварь игнорируется молча, без предупреждения — так же, как флаги загрузки
  Python в разделе 1. Пользователь, включивший `UV_MALWARE_CHECK=1`, может считать, что проверка
  прошла.
- Тексты `--help` и страницы `docs/` описывают оригинал и не менялись.

**Тесты.**

- Тесты, которым нужен работающий аудит или проверка, выключены новой фичей `test-audit`: модули
  `crates/uv/tests/build/audit.rs` (43 теста), `crates/uv/tests/tool/tool_audit.rs` (25 тестов) и
  шесть тестов в `crates/uv/tests/sync/sync.rs`. Они остались в репозитории и собираются с
  `--features test-audit`, но пройти в этой сборке не могут.
- Новые тесты: `crates/uv/tests/it/audit.rs` — отказ обеих команд без запросов к службе;
  `sync_malware_check_never_runs` в `sync.rs` — `sync` с включённой проверкой проходит без запросов.

**Файлы:** `crates/uv-project-commands/src/audit.rs`, `crates/uv-tool-commands/src/audit.rs`,
`crates/uv-settings/src/settings.rs`, `crates/uv/Cargo.toml`, `crates/uv/tests/build/main.rs`,
`crates/uv/tests/tool/main.rs`, `crates/uv/tests/it/main.rs`, `crates/uv/tests/it/audit.rs`,
`crates/uv/tests/sync/sync.rs`.

**Проверка.**

- Прогоны через заглушку-прокси, 10 команд: `uv audit` (без флагов, с `--service-url`, с
  `--offline`, с `UV_OFFLINE=1`), `uv tool audit` (`--all`, с `--service-url`, по имени
  инструмента), `sync --frozen` с включённой проверкой через переменную окружения и через
  `pyproject.toml`, `tool install` с включённой проверкой. Обращений в сеть нет. Тот же прогон на
  сборке до правок: `uv audit` и `uv tool audit` открывают соединение с `api.osv.dev`, `sync` с
  включённой проверкой отправляет `POST /v1/querybatch`.
- `uvx` и `tool install`: в проверенной сцене и сборка до правок не обращалась к OSV, поэтому для
  них прогон не различает сборки. Код у них общий с `sync`.
- Тесты: новые `audit_not_allowed`, `tool_audit_not_allowed` и `sync_malware_check_never_runs`
  проходят. Цель `build` — 193 из 193. Цель `tool` — 199 пройдено, 2 не прошли:
  `tool_install_git_lfs` и `tool_run_git_lfs` требуют Git LFS, которого нет на стенде. Цель `it` —
  294 пройдено, один тест не прошёл из-за таймаута соединения к `files.pythonhosted.org` и прошёл
  при повторном запуске. В цели `sync` — `sync_malware_check` 3 из 3, `show_settings` 46 из 46.
  `cargo fmt` и `cargo clippy` для `uv-settings`, `uv-project-commands`, `uv-tool-commands` и `uv` —
  без замечаний.

### Проверка изменений 1 и 2

- Прогоны через заглушку-прокси: 17 команд, включая `python install`, `venv`, `run`, `uvx` и `sync`
  с `--allow-python-downloads`, с `UV_PYTHON_DOWNLOADS=automatic` и с
  `python-downloads = "automatic"` в `uv.toml`. Обращений в сеть нет, все попытки загрузки
  отклонены. При наличии системного и управляемого интерпретатора одной версии выбирается системный,
  с `--managed-python` — управляемый.
- Тесты: цель `python` — 137 из 137, `build` — 236 из 236, юнит-тесты `uv-cli`,
  `uv-python-discovery`, `uv-python-types`, `uv-test` проходят. В цели `it` за два прогона не прошли
  только тесты с реальными обращениями к PyPI из-за таймаутов соединения; каждый из них проходит при
  отдельном прогоне. Цель `tool` — 224 из 226: двум тестам нужен Git LFS, которого нет на стенде.
  Цели `pip_install`, `sync` и `project` прогонялись только по затронутым тестам. `cargo fmt` и
  `cargo clippy` для затронутых крейтов — без замечаний.

## Команды без сети

Не обращаются в сеть (проверено прокси): `--version`, `init`, `python list`, `python find`,
`python pin`, `lock --check`, `tree`, `export`, `workspace list`, `workspace metadata`, `venv` (если
интерпретатор найден), `pip list`, `pip check`, `cache dir`, `tool list`, `auth dir`,
`self version`. Команды `tree`, `export` и `workspace metadata` ходят в индекс, только когда
`uv.lock` нужно обновить. Команды `auth` хранят и читают учётные данные и HTTP-клиент не используют.

В корпоративной сборке к списку относятся `audit` и `tool audit`: они отказывают до всякого
обращения в сеть.

С `UV_OFFLINE=1` (`--offline`, `offline = true`) uv работает только с кэшем: `sync` и `add`
выполняются без сети.

## Индекс пакетов

Основной функционал, без сети невозможен. Адреса по умолчанию заданы константами `PYPI_URL` и
`PYPI_ARTIFACT_BASE_URL` в `crates/uv-distribution-types/src/index_url.rs`.

С `UV_DEFAULT_INDEX`, указывающим на другой индекс, `add` обращается только к нему, а `uv.lock`
пересчитывается (проверено).

**`uv.lock` хранит адреса файлов.** Команды `--frozen` и `--locked` загружают именно их:
`sync --frozen` с пустым кэшем обращается к `files.pythonhosted.org` даже при замене индекса
(проверено). Способы обойти:

- пересоздавать `uv.lock` с внутренним индексом;
- proxy indexes (preview-фича `proxy-index`, не проверялись): `[[proxy-index]]` с
  `proxy-for = "pypi"` и `artifact-base-url` переписывает адреса из лок-файла на прокси;
- запретить хосты на уровне HTTP-клиента (см. «Уровни ограничения»).

Индекс по умолчанию в конфигурации:

```toml
[[index]]
name = "internal"
url = "https://nexus.corp.example/simple"
default = true
```

Переменные окружения: `UV_DEFAULT_INDEX`, `UV_INDEX`, `UV_FIND_LINKS`, `UV_INDEX_STRATEGY`,
`UV_NO_SOURCES`.

## Загрузка Python

В оригинале умолчания `python-downloads = "automatic"` и `python-preference = "managed"`:
управляемые интерпретаторы предпочтительнее системных, но система предпочтительнее загрузки. Если
подходящего интерпретатора нет, uv скачивает его сам, например в `venv --python 3.13`.

В корпоративной сборке загрузка запрещена, а системные интерпретаторы выбираются первыми — раздел
«Изменения корпоративной сборки».

В оригинале источники загрузки и их зеркала:

| Источник | Хост по умолчанию                                                                                                                                  | Зеркало: конфигурация, переменная, флаг                                                 |
| -------- | -------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| CPython  | `releases.astral.sh/github/python-build-standalone/releases/download/`, при сбое `github.com/astral-sh/python-build-standalone/releases/download/` | `python-install-mirror`, `UV_PYTHON_INSTALL_MIRROR`, `--mirror`; `UV_ASTRAL_MIRROR_URL` |
| PyPy     | `downloads.python.org/pypy`                                                                                                                        | `pypy-install-mirror`, `UV_PYPY_INSTALL_MIRROR`, `--pypy-mirror`                        |
| GraalPy  | `github.com/oracle/graalpython/releases/download`                                                                                                  | `graalpy-install-mirror`, `UV_GRAALPY_INSTALL_MIRROR`, `--graalpy-mirror`               |
| Pyodide  | `github.com/pyodide/pyodide/releases/download`                                                                                                     | `pyodide-install-mirror`, `UV_PYODIDE_INSTALL_MIRROR`, `--pyodide-mirror`               |

`UV_ASTRAL_MIRROR_URL` задаёт базовый адрес зеркала Astral для CPython, а также для `ruff`, `ty` и
`uv self update`. Когда зеркало задано, резервный переход на GitHub отключается (проверено для
`--mirror` и для манифеста `ruff`).

Способы ограничения в оригинале:

- `python-downloads = "never"`, `--no-python-downloads`, `UV_PYTHON_DOWNLOADS=never` — загрузки
  запрещены. `venv --python 3.13` завершается ошибкой, не обращаясь в сеть (проверено).
- `python-downloads = "manual"` — автоматическая загрузка отключена, `uv python install` работает.
- `python-preference = "only-system"`, `--no-managed-python`, `UV_NO_MANAGED_PYTHON` — управляемые
  интерпретаторы не используются.
- `UV_PYTHON_DOWNLOADS_JSON_URL` и `--python-downloads-json-url` задают список сборок. По умолчанию
  он вшит в бинарник. Если указан `http(s)`-адрес, список скачивается из сети; локальный путь сети
  не касается.

## `format` и `check`

Команды скачивают `ruff` и `ty`. Сначала — манифест версий
`releases.astral.sh/github/versions/main/v1/<имя>.ndjson` (при сбое —
`raw.githubusercontent.com/astral-sh/versions`), затем архив с `releases.astral.sh` (при сбое — с
`github.com/astral-sh/<ruff|ty>/releases/download`). Бинарник сохраняется в кэше, в каталоге
`binaries-v0/<имя>/<версия>/<платформа>/`.

- `RUFF=<путь>`, `TY=<путь>` — путь к готовому бинарнику, загрузки нет (проверено для `RUFF`). В
  `--help` этих переменных нет.
- `UV_ASTRAL_MIRROR_URL` — манифест и архив берутся только с зеркала (проверено для манифеста).
- `--version <X>` пропускает манифест, но архив всё равно скачивается.
- Флага или настройки, запрещающей загрузку, нет.

## `audit` и проверка на малварь

В корпоративной сборке обе команды и проверка отключены правкой кода и в сеть не обращаются — раздел
«Изменения корпоративной сборки». Ниже — поведение оригинала.

- `audit` и `tool audit` отправляют список пакетов на `api.osv.dev`. Адрес меняется только флагом
  `--service-url`: используется хост, путь заменяется на `/v1/querybatch` (проверено). В `--offline`
  команды завершаются ошибкой. Настройки и переменной окружения для адреса нет.
- Проверка на малварь при `sync` и других командах установки по умолчанию выключена. Её включают
  `audit.malware-check = true` или `UV_MALWARE_CHECK=1`. Адрес службы — `audit.malware-check-url`
  или `UV_MALWARE_CHECK_URL`, по умолчанию `api.osv.dev`. Проверяются пакеты, разрешённые через
  индекс по умолчанию.

## `publish`

По умолчанию загружает пакеты на `upload.pypi.org/legacy/`.

- `--publish-url`, `UV_PUBLISH_URL` — адрес загрузки.
- `--index <имя>`, `UV_PUBLISH_INDEX` — индекс из конфигурации с полем `publish-url`.
- `--trusted-publishing never` — отключает OIDC (trusted publishing).
- `--no-attestations`, `UV_PUBLISH_NO_ATTESTATIONS` — не отправлять аттестации.
- `--dry-run` — ничего не загружать.

## Git-зависимости и прямые адреса

- `git+https://…` выполняет системный `git`, uv лишь передаёт ему команды. Настройки, запрещающей
  git-зависимости, в uv нет. В `--offline` uv задаёт `GIT_ALLOW_PROTOCOL=file`, то есть запрещает
  удалённые протоколы.
- Для зависимостей на `github.com` uv обращается к
  `api.github.com/repos/<owner>/<repo>/commits/<ref>`, чтобы обойтись без `git fetch`. Переменная
  `UV_NO_GITHUB_FAST_PATH` это отключает.
- `uv run https://gist.github.com/<id>` получает скрипт через `api.github.com/gists/<id>`.
- Прямые адреса в требованиях (`pkg @ https://…`, архивы, `--with`) ведут на любой хост из
  требования.

## Уровни ограничения

| Уровень                      | Что даёт                                                                                                                   | Ограничение                                                                                                                                                                                                                                                                                                |
| ---------------------------- | -------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Конфигурация                 | `/etc/uv/uv.toml` (macOS, Linux), `%PROGRAMDATA%\uv\uv.toml` (Windows) задаёт значения по умолчанию для всех настроек выше | Низший приоритет: командная строка > переменные окружения > конфигурация проекта > пользователя > системы. Пользователь отменяет любое значение. Переменная `UV_NO_SYSTEM_CONFIG` отключает файл.                                                                                                          |
| Правка исходников            | Адреса и значения по умолчанию зашиваются в бинарник                                                                       | Cargo-фич для сети нет (есть `self-update`, `native-auth`, `performance`), нужна правка кода. Значение по умолчанию пользователь может переопределить. Запрет получается, когда код принудительно выдаёт одно значение независимо от настроек — так сделано с `python-downloads` и с проверкой на малварь. |
| Список хостов в HTTP-клиенте | Запросы к хостам вне списка отклоняются                                                                                    | Закрывает `--frozen` и прямые адреса. Требует правки кода. Git ограничивается отдельно: настройками `git` или прокси.                                                                                                                                                                                      |

## Точки в исходниках

| Что                                                                        | Где                                                                                                              |
| -------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| Индекс по умолчанию `https://pypi.org/simple`                              | `crates/uv-distribution-types/src/index_url.rs:27` (`PYPI_URL`)                                                  |
| База файлов PyPI `https://files.pythonhosted.org/packages/`                | `crates/uv-distribution-types/src/index_url.rs:29` (`PYPI_ARTIFACT_BASE_URL`)                                    |
| Зеркало Astral `https://releases.astral.sh`, чтение `UV_ASTRAL_MIRROR_URL` | `crates/uv-static/src/lib.rs:34`                                                                                 |
| Резервный адрес CPython на GitHub                                          | `crates/uv-python-managed/src/downloads.rs:186` (`CPYTHON_DOWNLOADS_URL_PREFIX`)                                 |
| Адреса PyPy, GraalPy, Pyodide                                              | `crates/uv-python-managed/src/downloads.rs`, функция `download_urls_with_astral_mirror`                          |
| Манифест и архивы `ruff`, `ty`, `uv`                                       | `crates/uv-bin-install/src/lib.rs:284`                                                                           |
| Адрес `publish`                                                            | `crates/uv-cli/src/settings.rs:82` (`PYPI_PUBLISH_URL`)                                                          |
| **Отказ `audit`** (правка)                                                 | `crates/uv-project-commands/src/audit.rs:65`                                                                     |
| **Отказ `tool audit`** (правка)                                            | `crates/uv-tool-commands/src/audit.rs:49`                                                                        |
| **Проверка на малварь выключена** (правка: всегда `false`)                 | `crates/uv-settings/src/settings.rs:3135`, единственная точка вычисления настройки                               |
| Общий запрос аудита: OSV и статусы проектов в индексе                      | `crates/uv-audit-operations/src/lib.rs:41` (`audit_lock`)                                                        |
| Выполнение проверки на малварь                                             | `crates/uv-environment-operations/src/malware.rs:95` (`maybe_check_malware`), `:47` (`check_resolution_malware`) |
| Адрес службы `audit`                                                       | `crates/uv-audit/src/service/osv.rs:30`                                                                          |
| Проверка на малварь: значения по умолчанию                                 | `crates/uv-settings/src/settings.rs:3065`                                                                        |
| **Запрет загрузки Python** (правка: всегда `Never`)                        | `crates/uv-cli/src/settings.rs:160`, единственная точка подстановки настройки для всех команд                    |
| `python-preference`: умолчание `system` (правка; в оригинале `managed`)    | `crates/uv-python-types/src/request.rs:90`                                                                       |
| Гейт загрузки при поиске интерпретатора                                    | `crates/uv-python-discovery/src/installation.rs:218`                                                             |
| Отказ `python install` и `python upgrade` при запрете                      | `crates/uv-python-commands/src/install.rs:571`                                                                   |
| GitHub API: резолв SHA, gist                                               | `crates/uv-git/src/resolver.rs:162`, `crates/uv-project-commands/src/run.rs:1883`                                |

Номера строк — для коммита `d2f866726`, кроме отмеченных «правка»: они даны для кода корпоративной
сборки.

## Проверка сборки

Заглушка-прокси отвечает `403` и записывает первую строку каждого запроса. Для `https` в логе
`CONNECT <хост>:443`, для `http` — метод и полный адрес.

```python
"""Logging stub proxy: records the first request line of every connection, answers 403."""

import socket
import sys
import threading

LOG = sys.argv[1]
PORT = int(sys.argv[2])


def handle(conn):
    try:
        conn.settimeout(3)
        data = b""
        while b"\n" not in data and len(data) < 16384:
            chunk = conn.recv(4096)
            if not chunk:
                break
            data += chunk
        first = data.split(b"\r\n", 1)[0].split(b"\n", 1)[0].decode("latin-1").strip()
        with open(LOG, "a") as log:
            log.write(f"REQ {first}\n")
        conn.sendall(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    except Exception as exc:  # noqa: BLE001 - diagnostic stub
        with open(LOG, "a") as log:
            log.write(f"ERR {exc!r}\n")
    finally:
        conn.close()


server = socket.socket()
server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
server.bind(("127.0.0.1", PORT))
server.listen(64)
while True:
    connection, _ = server.accept()
    threading.Thread(target=handle, args=(connection,), daemon=True).start()
```

Запуск:

```bash
mkdir -p /tmp/uv-probe && cd /tmp/uv-probe
# сохранить скрипт как proxylog.py
P=http://127.0.0.1:18080
python3 -I proxylog.py "$PWD/proxy.log" 18080 &
export HTTP_PROXY=$P HTTPS_PROXY=$P ALL_PROXY=$P http_proxy=$P https_proxy=$P all_proxy=$P
unset NO_PROXY no_proxy
uv add anyio    # в proxy.log: REQ CONNECT pypi.org:443
```

Кэш следует очистить (`UV_CACHE_DIR` с пустым каталогом): иначе `sync` возьмёт файлы из кэша и
обращений в логе не будет. Для корпоративной сборки в логе не должно быть хостов, кроме внутренних.

Проверка запрета загрузки Python: с пустыми `UV_CACHE_DIR` и `UV_PYTHON_INSTALL_DIR` выполнить
`uv python install 3.13` и `uv venv --python 3.13`, в том числе с `--allow-python-downloads` и с
`UV_PYTHON_DOWNLOADS=automatic`. Ожидается отказ с подсказкой про `'never'` и пустой лог.

Проверка запрета аудита: в проекте с `uv.lock` выполнить
`uv audit --service-url http://127.0.0.1:18080/` и
`uv tool audit --all --service-url http://127.0.0.1:18080/`, затем
`UV_MALWARE_CHECK=1 UV_MALWARE_CHECK_URL=http://127.0.0.1:18080/ uv sync --frozen --preview-features malware-check`.
Ожидается отказ с `Auditing is not allowed in this build`, успешный `sync` и пустой лог.

## Открытые вопросы

1. Какие внутренние ресурсы доступны: зеркало индекса пакетов, зеркало для загрузки Python или
   только предустановленные интерпретаторы.
2. Что делать с командами `format`, `check`, `publish`: направить на внутренние адреса или убрать из
   сборки.
3. Должен ли `sync` и `run` без `--python` завершаться ошибкой, если версии из `.python-version`
   нет, вместо выбора лучшего установленного интерпретатора (см. «Загрузка Python»).

Решено: ограничения делаются запретами на уровне кода, а не умолчаниями. У пользователя нет прав
администратора, а умолчание снимается любым `pyproject.toml`. Так сделаны запрет загрузки Python и
отключение аудита с проверкой на малварь.
