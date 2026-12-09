# Локальная сборка uv для macOS (macOS 15)

Повторяет официальные джобы `macos-aarch64-uv` и `macos-x86_64-uv` из
`.github/workflows/build-release-binaries.yml`: те же инструменты, версии и шаги. Отличия от
оригинала: фича `self-update` выключена в обеих сборках, в исходники внесены правки корпоративной
сборки для ограничения сети (перечень и поведение — в `network.md`).

Рецепт проверен на macOS 15.6 (Apple Silicon) с Command Line Tools, полный Xcode не требуется.
Команды выполняются по порядку из корня репозитория.

## Что собрать

| Цель                   | PGO                           | `self-update` | Результат в `dist/`                                 |
| ---------------------- | ----------------------------- | ------------- | --------------------------------------------------- |
| `aarch64-apple-darwin` | да, как в оригинальной джобе  | нет           | `uv-aarch64-apple-darwin.tar.gz`, `.sha256`, колесо |
| `x86_64-apple-darwin`  | нет, как в оригинальной джобе | нет           | `uv-x86_64-apple-darwin.tar.gz`, `.sha256`, колесо  |

- **Инструменты:** `rustc 1.100.0` (из `rust-toolchain.toml`), maturin 1.16.0, `cargo-auditable`
  0.7.6, Python 3.11 для скриптов сборки.
- **aarch64:** обучение PGO без `self-update`, затем release-сборка с `-Cprofile-use` и линковкой
  `rust-lld` с ICF.
- **x86_64:** кросс-сборка release с `rust-lld` и ICF.

## Четыре правила

1. **Обучение PGO и release-сборка собираются с одним набором фич.** Профиль сопоставляется с кодом
   по именам функций, а в них входит хеш крейта, зависящий от фич. Поэтому в обучении стоит
   `--features ''`, а в `maturin build` нет `--features`. С профилем, обученным с `self-update`,
   бинарник получается на 20% крупнее (34,3 МБ вместо 28,7 МБ) и без выигрыша от PGO.
2. **`maturin` принимает только полные триплеты.** Короткое имя (`aarch64`) разворачивает в триплет
   `maturin-action` в CI. Сам `maturin` передаёт `--target` в `rustc` как есть и падает с
   `could not find specification for target`.
3. **`uv self update --help` печатает подсказку в любой сборке**: подкоманда всегда есть в парсере.
   Признак сборки без фичи — ошибка `cannot update itself` у `uv self update --dry-run`.
4. **Для x86_64 сбрасывайте `MACOSX_DEPLOYMENT_TARGET`.** Переменная из шага PGO действует и на
   следующую сборку, `maturin` её не переопределяет, и x86_64 потребует macOS 11 вместо 10.12.

## 1. Подготовка машины

На стенде, где рецепт проверялся, инструменты уже установлены. Проверка версий:

```bash
source "$HOME/.cargo/env"                    # cargo и rustup
rustc --version                              # rustc 1.100.0
maturin --version                            # maturin 1.16.0
cargo install --list | grep cargo-auditable  # cargo-auditable v0.7.6
python3.11 --version                         # Python 3.11.x
```

Если чего-то нет:

```bash
xcode-select --install                       # Command Line Tools: clang, SDK, git
brew install python@3.11 pipx cmake
pipx install --python python3.11 maturin==1.16.0
pipx ensurepath                              # maturin попадает в ~/.local/bin
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
```

После установки откройте новую оболочку или выполните `source "$HOME/.cargo/env"`.

`cmake` для macOS не нужен: `aws-lc-sys` на обеих архитектурах компилирует исходники через `clang`,
а CMake использует для FIPS-сборок и платформ без готовых привязок.

## 2. Исходники

```bash
git clone <репозиторий> uv
cd uv
git checkout 0.13.12                        # или нужный коммит
```

Все команды ниже выполняются из корня репозитория: `rustup` выбирает инструмент `1.100.0` по файлу
`rust-toolchain.toml` из текущего каталога.

Скрипт `scripts/build_uv_pgo.py` должен поддерживать опцию `--features`:

```bash
python3.11 scripts/build_uv_pgo.py --help | grep -- --features   # должна напечататься строка
```

## 3. Окружение

```bash
export AWS_LC_SYS_USE_SYSTEM=0               # AWS-LC из Cargo.lock, а не системная
export CARGO_INCREMENTAL=0
export CARGO_NET_RETRY=10
export CARGO_TERM_COLOR=always
export RUSTUP_MAX_RETRIES=10
export UV_LOCKED=1
export CARGO="$PWD/scripts/cargo.sh"         # cargo → cargo auditable
scripts/install-cargo-extensions.sh          # cargo-auditable 0.7.6
rustup component add llvm-tools-preview      # llvm-profdata для слияния профилей PGO
python3.11 scripts/transform_readme.py --target pypi
```

`rust-lld` входит в компонент `rustc`, отдельного компонента с таким именем в 1.100.0 нет.
`transform_readme.py` изменяет `README.md` в рабочем дереве; шаг 7 возвращает его.

## 4. aarch64: обучение PGO и release-сборка

Обучение: инструментированная сборка и прогоны реальных проектов.

```bash
export MACOSX_DEPLOYMENT_TARGET=11.0         # та же цель, что у maturin в release-сборке
export RUSTFLAGS="-C linker=rust-lld -C linker-flavor=ld64.lld -C link-arg=--icf=safe"
export UV_DEFAULT_INDEX=https://pypi.org/simple   # в обучающей сборке нет индекса по умолчанию
python3.11 scripts/build_uv_pgo.py \
  --target aarch64-apple-darwin \
  --target-dir "$PWD/target/uv-pgo" \
  --train-only \
  --features ''                              # те же фичи, что в команде ниже
```

Обучающая сборка — тоже корпоративная: без индекса по умолчанию (`network.md`, раздел 5) учебные
проекты не разрешаются, и обучение остановится на первом `pip compile`. Поэтому индекс PyPI задаётся
переменной `UV_DEFAULT_INDEX`; она нужна только команде обучения, в бинарник ничего не вшивается.
Переменную не переносите в release-сборки: это настройка окружения машины сборки.

Release-сборка с профилем:

```bash
export RUSTFLAGS="-C linker=rust-lld -C linker-flavor=ld64.lld -C link-arg=--icf=safe -Cprofile-use=$PWD/target/uv-pgo/uv.profdata"
export CFLAGS="-fno-profile-generate -fno-profile-use"
export CXXFLAGS="-fno-profile-generate -fno-profile-use"
maturin build --release --locked --target aarch64-apple-darwin --compatibility pypi --out dist
```

Профиль привязан к набору фич и хранится в `target/uv-pgo/uv.profdata`. При замене файла профиля
Cargo пересобирает зависящие от него крейты, отдельная очистка не нужна.

## 5. x86_64: кросс-сборка без PGO

Повторяет джобу `macos-x86_64-uv`.

```bash
rustup target add x86_64-apple-darwin
unset CFLAGS CXXFLAGS MACOSX_DEPLOYMENT_TARGET   # maturin ставит для x86_64 цель 10.12
export RUSTFLAGS="-C linker=rust-lld -C linker-flavor=ld64.lld -C link-arg=--icf=safe"
maturin build --release --locked --target x86_64-apple-darwin --compatibility pypi --out dist
```

## 6. Архив и проверка

```bash
T=aarch64-apple-darwin                       # затем T=x86_64-apple-darwin
RUFF_VERSION=0.15.22                         # из диапазона uv: >=0.15,<0.16
TY_VERSION=1.1.0                             # из диапазона uv: >=0,<2
A=https://releases.astral.sh/github
fetch() {                                    # $1 — ruff или ty, $2 — версия
  ( cd "bundle-$T/$1" &&
    curl -fsSL -O "$A/$1/releases/download/$2/$1-$T.tar.gz" \
      -O "$A/$1/releases/download/$2/$1-$T.tar.gz.sha256" &&
    shasum -a 256 -c "$1-$T.tar.gz.sha256" &&
    tar xzf "$1-$T.tar.gz" )
}
mkdir -p "uv-$T" "bundle-$T/ruff" "bundle-$T/ty"
cp "target/$T/release/uv" "target/$T/release/uvx" "uv-$T/"
fetch ruff "$RUFF_VERSION"
fetch ty "$TY_VERSION"
cp "bundle-$T/ruff/ruff-$T/ruff" "bundle-$T/ty/ty-$T/ty" "uv-$T/"
ls -l "uv-$T"                                 # четыре файла: uv, uvx, ruff, ty
tar czvf "uv-$T.tar.gz" "uv-$T"
shasum -a 256 "uv-$T.tar.gz" > "uv-$T.tar.gz.sha256"
mv "uv-$T.tar.gz" "uv-$T.tar.gz.sha256" dist/
rm -r "uv-$T" "bundle-$T"
```

Архивы кладутся в `dist/` рядом с колёсами: каталог есть в `.gitignore`, а файлы в корне репозитория
нет.

В архиве четыре файла: `uv`, `uvx`, `ruff` и `ty`. `ruff` и `ty` — официальные бинарники Astral
(лицензия MIT), по паре на цель сборки; скачивает их машина сборки, у пользователя сети нет. В этой
сборке `uv format` и `uv check` не скачивают их: берут `ruff`/`ty` сначала из `PATH`, затем из
каталога, где лежит сам `uv`, иначе завершаются ошибкой (`network.md`, раздел 6). Версии берите из
диапазонов, из которых оригинальная uv выбирает по умолчанию, и обновляйте вместе с дистрибутивом.
Архив для aarch64 вырастает с 14,8 до 39,9 МБ, для x86_64 — с 17,2 до 43,0 МБ.

Проверка aarch64:

```bash
B=target/aarch64-apple-darwin/release
./$B/uv --version
./$B/uv self update --dry-run
lipo -archs $B/uv
otool -L $B/uv
codesign -dv $B/uv
vtool -show-build $B/uv
ls -la $B/uv
```

Ожидаемый результат:

| Проверка                   | Значение                                                                                      |
| -------------------------- | --------------------------------------------------------------------------------------------- |
| `uv --version`             | `uv 0.13.12+<N> (<хеш> <дата> aarch64-apple-darwin)`                                          |
| Размер `uv`                | около 29,3 МБ. Около 34 МБ — профиль не применился, фичи в обучении и сборке не совпали       |
| `uv self update --dry-run` | `error: uv was installed through an external package manager and cannot update itself`, код 2 |
| `lipo -archs`              | `arm64`                                                                                       |
| `otool -L`                 | только системные библиотеки                                                                   |
| `codesign -dv`             | ad-hoc подпись линковщика                                                                     |
| `vtool -show-build`        | `minos 11.0`                                                                                  |

Проверка x86_64 (на Apple Silicon нужен Rosetta):

```bash
B=target/x86_64-apple-darwin/release
arch -x86_64 $B/uv --version
arch -x86_64 $B/uv self update --dry-run
lipo -archs $B/uv
vtool -show-build $B/uv
ls -la $B/uv
```

Ожидаемый результат: в версии `x86_64-apple-darwin`, размер `uv` около 38,8 МБ, та же ошибка
`cannot update itself`, `lipo -archs` — `x86_64`, `vtool -show-build` — `sdk 10.12`, подписи нет.
Под Rosetta uv этой сборки не видит интерпретаторы ARM: командам, которым нужен Python (например,
`uv venv`), укажите универсальный или x86_64 интерпретатор через `--python /usr/bin/python3`.

Проверка `ruff` и `ty` (до упаковки, в каталоге `uv-$T/`):

```bash
mkdir -p /tmp/uv-check && echo 'x = 1' > /tmp/uv-check/main.py
D=uv-aarch64-apple-darwin
$D/ruff --version && $D/ty --version
$D/uv format --directory /tmp/uv-check --show-version --check
$D/uv check --no-project --directory /tmp/uv-check --show-version
```

Ожидаемый результат: `ruff 0.15.22`, `ty 1.1.0 (<хеш> <дата>)`; `format` печатает версию `ruff` и
`1 file already formatted`, `check` — `Using ty 1.1.0 (<хеш> <дата>)` и `All checks passed!`. Если
на машине сборки в `PATH` есть свой `ruff` или `ty`, будут показаны их версии: `PATH` важнее
каталога с `uv`. Для x86_64 те же команды выполняются под Rosetta — с `arch -x86_64` перед `ruff`,
`ty` и `uv`. Без `ruff` и `ty` ни в `PATH`, ни рядом с `uv` обе команды завершаются ошибкой
`cannot download` с кодом 2.

Автопроверка основных команд:

```bash
scripts/dist-test.sh                              # архив из каталога скрипта
PYTHON=/usr/bin/python3 scripts/dist-test.sh x86_64-apple-darwin
UV=<каталог>/uv scripts/dist-test.sh               # установленная копия вместо архива
```

Архив и его `.sha256` кладутся в каталог скрипта. Скрипт разворачивает архив, сверив контрольную
сумму, создаёт мини-проекты через `uv init` и по одному разу вызывает основные команды из
`uv --help` с настройками по умолчанию, без сети: `run`, `add`, `remove`, `sync`, `lock`, `export`,
`tree`, `version`, `format`, `check`, `build`, `tool`, `python`, `pip`, `venv`, `workspace`,
`cache`, `self`. Команды, которым в этой сборке нужны индекс или загрузка (`add` с пакетом из
реестра, `publish`, `audit`, `python install`, `format` и `check` без бинарников рядом с `uv`),
должны отказать с ожидаемым сообщением. Для x86_64 под Rosetta нужен универсальный интерпретатор.
Рабочий каталог — `dist-test-work` рядом со скриптом, перед запуском он удаляется и создаётся
заново. При провале или `KEEP=1` он остаётся в нём до следующего запуска, с полным выводом команд.

С внешними источниками те же команды проверяет `scripts/dist-test-online.sh`: мини-проект
подключается к настоящему индексу, пакеты `requests`, `rich`, `flask` и `pytest` скачиваются и
разрешаются вместе с их зависимостями, запреты сборки должны действовать и при настроенном индексе.
Индекс задаётся переменной `INDEX`, по умолчанию PyPI; скрипт передаёт его командам аргументом
`--default-index`; нужен доступ к индексу. Рабочий каталог тот же, `dist-test-work` рядом со
скриптом.

```bash
scripts/dist-test-online.sh
INDEX=https://<внутренний-индекс>/simple PYTHON=/usr/bin/python3 \
  scripts/dist-test-online.sh x86_64-apple-darwin
```

Для дистрибутива Linux те же проверки выполняют `scripts/dist-test-linux.sh` и
`scripts/dist-test-linux-online.sh`: цель `x86_64-unknown-linux-gnu` определяется по `uname -m`,
поэтому аргумент не нужен. Достаточно одного архива `uv-x86_64-unknown-linux-gnu.tar.gz` рядом со
скриптом; если рядом лежит и его `.sha256`, контрольная сумма проверяется.

```bash
scripts/dist-test-linux.sh
scripts/dist-test-linux-online.sh
```

Для дистрибутива Windows те же проверки выполняют `scripts/dist-test-windows.ps1` и
`scripts/dist-test-windows-online.ps1` на Windows PowerShell 5.1, который входит в Windows: цель
`x86_64-pc-windows-msvc` определяется по `%PROCESSOR_ARCHITECTURE%`, поэтому аргумент не нужен.
Достаточно одного архива `uv-x86_64-pc-windows-msvc.zip` рядом со скриптом; если рядом лежит и его
`.sha256`, контрольная сумма проверяется. Переменные окружения те же: `INDEX`, `UV`, `PYTHON` и
`KEEP`.

```powershell
powershell -ExecutionPolicy Bypass -File scripts/dist-test-windows.ps1
powershell -ExecutionPolicy Bypass -File scripts/dist-test-windows-online.ps1
```

## 7. Возврат README.md

```bash
git checkout README.md
```

## Что нужно знать

- **Время и место.** На 6 ядрах и 10 ГБ RAM обучение занимает около 12 минут при холодном кэше
  учебных проектов и около 6 минут при тёплом, release-сборка aarch64 — 7–9 минут, x86_64 — 9–12
  минут. Пиковое потребление `rustc` при fat LTO — до 5 ГБ, swap не требуется. Под `target/` — около
  12 ГБ, из них 8 ГБ — обучение.
- **Сеть для PGO.** Обучение скачивает пакеты с PyPI. Учебные версии Python обучающая сборка скачать
  не может: в ней действует запрет на загрузку Python. Положите их в `<target-dir>/corpus/python` до
  запуска обучения любой сборкой uv с доступом к сети, например официальной:

  ```bash
  UV_PYTHON_INSTALL_DIR="$PWD/target/uv-pgo/corpus/python" \
    uv python install --no-bin --no-registry 3.12 3.13 3.14
  ```

  Если нужной версии в каталоге нет, обучение остановится на шаге `python install` с сообщением
  `Python downloads are not allowed`. Профиль, обученный до правок корпоративной сборки, не
  подойдёт: набор фич изменился (`test-defaults` больше не включает `test-python-managed`), а хеш
  крейта входит в имена функций, по которым сопоставляется профиль. Без доступа к сети пропустите
  обучение и уберите `-Cprofile-use` из `RUSTFLAGS`: бинарник будет работать, но станет крупнее и
  медленнее.

- **Подпись.** Официальные бинарники подписываются Developer ID и нотаризуются отдельной джобой с
  ключами Astral. Локально aarch64 получает только ad-hoc подпись линковщика, x86_64 — никакой:
  подпись линковщика ставится только на arm64. Gatekeeper блокирует скачанный файл, пока не снят
  quarantine. Со своим сертификатом подпишите бинарники скриптом
  `scripts/codesign-macos.sh <identity> <binary>` и нотаризуйте через `xcrun notarytool`. `ruff` и
  `ty` из раздела 6 — той же командой, для каждого файла: `ty` 1.1.0 распространяется с подписью
  Astral, `ruff` 0.15.22 — только с ad-hoc подписью линковщика.
- **Байты не совпадут с официальными.** Профиль PGO каждый раз немного другой. Размер близок к
  официальному: 29,3 МБ против 28,5 МБ для aarch64. В строке версии локальной сборки есть число
  коммитов после релизного тега, хеш и дата, у официальной их нет.
- **Выигрыш PGO.** Размер бинарника меньше на 16%. На установке крупного колеса время меньше на
  несколько процентов, на коротких резолвах с тёплым кэшем разницы нет.
- **Шаг `demudhra` из воркфлоу не нужен.** Он правит сертификаты в образе CI-раннера и к сборке
  отношения не имеет.

## Если нужен self-update

Добавьте `--features self-update` в команду `maturin build` и уберите `--features ''` из обучения:
по умолчанию скрипт собирает обучающую сборку с этой фичей. Набор фич в обучении и в сборке снова
должен совпасть. Профиль для другого набора фич обучайте в отдельный каталог, например
`--target-dir "$PWD/target/uv-pgo-self-update"`, и указывайте его в `-Cprofile-use`.

## Без скачивания Python

В корпоративной сборке загрузка Python запрещена правкой кода (`network.md`, раздел «Загрузка
Python»): `python install`, `python upgrade` и автоматическая загрузка отключены независимо от
флагов, переменных окружения и конфигурации. Файл `/etc/uv/uv.toml` для этого не нужен. Python
должен быть установлен на машине заранее: умолчание `python-preference` — `system`, сначала берутся
системные интерпретаторы.

## То же в CI

Воркфлоу `.github/workflows/build-release-archives.yml` собирает без `self-update`; джобы macOS в
нём закомментированы, поэтому релиз `build` содержит архивы Linux и Windows. Джобы с обучением
(`linux-uv`, `windows-uv`, `macos-aarch64-uv`) выполняют условия раздела «Сеть для PGO» и правило 1:

- **Учебные Python.** Каталог `corpus` в CI пуст, поэтому перед обучением шаги «Install official uv»
  и «Install training Pythons» ставят официальной uv (`OFFICIAL_UV_VERSION` — `0.13.12`, релиз, на
  котором основана сборка) интерпретаторы 3.12, 3.13 и 3.14 в `target/uv-pgo/corpus/python` —
  командой из раздела «Сеть для PGO». Список версий задан в шаге явно — это версии `CORPUS_PROJECTS`
  из `scripts/build_uv_pgo.py`, кроме той, на которой работает скрипт. При изменении корпуса
  поправьте список в шаге.
- **Индекс для обучения.** `UV_DEFAULT_INDEX=https://pypi.org/simple` задан только у команды
  обучения, в release-сборку не попадает.
- **Фичи.** Обучение идёт с фичами release-сборки: `--features ''` в Linux и macOS,
  `--features windows-gui-bin` в Windows. С фичей по умолчанию (`self-update`) профиль не
  применяется: `uv` джобы `macos-aarch64-uv` весит 34,1 МБ вместо 28,7 МБ, архив — 16,4 МБ вместо
  14,8 МБ.
- **`ruff` и `ty` в архивах.** Шаг «Bundle ruff and ty» в каждой джобе скачивает `ruff` 0.15.22 и
  `ty` 1.1.0 с `releases.astral.sh` для своей цели и кладёт их в архив рядом с `uv` (`ruff.exe` и
  `ty.exe` в zip для Windows), как раздел 6. Версии и контрольные суммы архивов закреплены в
  `scripts/bundle-ruff-ty.sh`, при обновлении версий меняйте их там.
