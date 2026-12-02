# Локальная сборка uv для macOS ARM (macOS 15)

Сборка повторяет официальную джобу `macos-aarch64-uv` из
`.github/workflows/build-release-binaries.yml`: те же инструменты, версии и шаги.

Рецепт переведён из воркфлоу построчно и на macOS ещё не выполнялся. Запускайте команды по шагам в
корне репозитория и сверяйте результат после каждого шага.

## Что получится

- **Инструменты:** `rustc 1.100.0` (из `rust-toolchain.toml`), maturin 1.16.0, `cargo-auditable`
  0.7.6, Python 3.11 для скриптов сборки.
- **Метод:** обучение PGO, затем release-сборка с `-Cprofile-use` и линковкой `rust-lld` с ICF.
- **Результат:** `uv-aarch64-apple-darwin.tar.gz` с каталогом `uv-aarch64-apple-darwin/`, внутри
  которого `uv` и `uvx`, плюс `uv-aarch64-apple-darwin.tar.gz.sha256`.

## 1. Подготовка машины

```bash
xcode-select --install                      # clang, git
brew install python@3.11 pipx cmake
pipx install maturin==1.16.0
pipx ensurepath
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
```

После этого откройте новую оболочку или выполните `source "$HOME/.cargo/env"`, чтобы `cargo` и
`rustup` попали в `PATH`.

`cmake` есть в образе CI-раннера. Локально он понадобится, если TLS-библиотека `aws-lc-sys` будет
собираться через CMake.

## 2. Исходники

```bash
git clone <репозиторий> uv
cd uv
git checkout 0.13.12                       # или нужный коммит
```

Все команды ниже выполняются из корня репозитория: `rustup` выбирает инструмент `1.100.0` по файлу
`rust-toolchain.toml` из текущего каталога.

## 3. Окружение

```bash
export AWS_LC_SYS_USE_SYSTEM=0              # AWS-LC из Cargo.lock, а не системная
export CARGO_INCREMENTAL=0
export CARGO_NET_RETRY=10
export CARGO_TERM_COLOR=always
export RUSTUP_MAX_RETRIES=10
export UV_LOCKED=1
export CARGO="$PWD/scripts/cargo.sh"        # cargo → cargo auditable
```

## 4. Сборка

```bash
scripts/install-cargo-extensions.sh         # cargo-auditable 0.7.6
rustup component add llvm-tools-preview rust-lld
python3.11 scripts/transform_readme.py --target pypi
```

Обучение PGO: инструментированная сборка и прогоны реальных проектов.

```bash
export MACOSX_DEPLOYMENT_TARGET=11.0        # та же цель, что у maturin в release-сборке
export RUSTFLAGS="-C linker=rust-lld -C linker-flavor=ld64.lld -C link-arg=--icf=safe"
python3.11 scripts/build_uv_pgo.py \
  --target aarch64-apple-darwin \
  --target-dir "$PWD/target/uv-pgo" \
  --train-only
```

Release-сборка с профилем.

```bash
export RUSTFLAGS="-C linker=rust-lld -C linker-flavor=ld64.lld -C link-arg=--icf=safe -Cprofile-use=$PWD/target/uv-pgo/uv.profdata"
export CFLAGS="-fno-profile-generate -fno-profile-use"
export CXXFLAGS="-fno-profile-generate -fno-profile-use"
maturin build --release --locked --target aarch64 \
  --features self-update --compatibility pypi --out dist
```

## 5. Архив и проверка

```bash
T=aarch64-apple-darwin
mkdir -p "uv-$T"
cp "target/$T/release/uv" "target/$T/release/uvx" "uv-$T/"
tar czvf "uv-$T.tar.gz" "uv-$T"
shasum -a 256 "uv-$T.tar.gz" > "uv-$T.tar.gz.sha256"
```

Ожидаемый результат проверки:

```bash
./target/$T/release/uv --version            # uv 0.13.12 (<hash> <дата> aarch64-apple-darwin)
lipo -archs target/$T/release/uv            # arm64
otool -L target/$T/release/uv               # только системные библиотеки
codesign -dv target/$T/release/uv           # ad-hoc подпись линковщика
```

## Что нужно знать

- **Сеть для PGO.** Обучение скачивает пакеты с PyPI и учебные версии Python с GitHub. Без доступа
  пропустите обучение и уберите `-Cprofile-use` из `RUSTFLAGS`: бинарник будет работать, но станет
  крупнее и медленнее.
- **Время и место.** Две release-сборки плюс обучение: десятки минут и десятки гигабайт под
  `target/`.
- **Подпись.** Официальные бинарники подписываются Developer ID и нотаризуются отдельной джобой с
  ключами Astral. Локально получается только ad-hoc подпись: Gatekeeper блокирует скачанный файл,
  пока не снят quarantine. Со своим сертификатом подпишите бинарники скриптом
  `scripts/codesign-macos.sh <identity> <binary>` и нотаризуйте через `xcrun notarytool`.
- **Байты не совпадут с официальными.** Профиль PGO каждый раз немного другой. В строке версии
  локальной сборки есть хеш и дата коммита, у официальной их нет.
- **Шаг `demudhra` из воркфлоу не нужен.** Он правит сертификаты в образе CI-раннера и к сборке
  отношения не имеет.

## Корпоративная сборка

- **Без самостоятельного обновления.** Уберите `--features self-update` из команды `maturin build`:
  `uv self update` будет выдавать ошибку. Скрипт PGO собирает обучающую сборку с этой фичей
  (`scripts/build_uv_pgo.py`), на итоговый бинарник это не влияет.
- **Без скачивания Python.** Фичи сборки для этого нет, используется настройка времени выполнения.
  Положите на машины файл `/etc/uv/uv.toml` (Windows: `%PROGRAMDATA%\uv\uv.toml`) с содержимым
  `python-downloads = "never"`. Пользователь может переопределить его своей конфигурацией,
  переменной `UV_PYTHON_DOWNLOADS` или флагом `--no-config`.

## Кросс-компиляция x86_64

Повторяет джобу `macos-x86_64-uv`: на той же машине, без PGO.

```bash
rustup target add x86_64-apple-darwin
export RUSTFLAGS="-C linker=rust-lld -C linker-flavor=ld64.lld -C link-arg=--icf=safe"
unset CFLAGS CXXFLAGS
maturin build --release --locked --target x86_64 \
  --features self-update --compatibility pypi --out dist
lipo -archs target/x86_64-apple-darwin/release/uv    # x86_64
```
