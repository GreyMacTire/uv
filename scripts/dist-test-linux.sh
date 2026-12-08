#!/bin/bash
# Дымовая проверка собранного дистрибутива uv для Linux.
#
# Основные команды из `uv --help` вызываются по одному разу с настройками по умолчанию
# на мини-проектах, которые создаёт сам `uv init`. Сеть не нужна: зависимости берутся из
# мини-проектов, а команды, которым в этой сборке нужны индекс или загрузка, должны отказать
# с ожидаемым сообщением (network.md). Разрешение зависимостей из настоящего индекса и `auth`
# (учётная запись на сервере Astral) скрипт не проверяет.
#
#   scripts/dist-test-linux.sh [x86_64-unknown-linux-gnu]
#
# Без аргумента берётся архив из каталога самого скрипта: uv-<цель>.tar.gz нужно положить рядом со
# скриптом. Рядом с ним может лежать uv-<цель>.tar.gz.sha256: тогда контрольная сумма проверяется.
# Переменные окружения:
#   UV      путь к установленному uv вместо архива — для проверки места установки
#   PYTHON  интерпретатор для окружений: его каталог ставится первым в PATH, uv находит его сам,
#           как и без подсказки, например PYTHON=/usr/bin/python3. Python должен быть установлен
#           на машине: эта сборка его не скачивает
#   KEEP=1  не удалять рабочий каталог: в нём остаются мини-проекты и commands.log со всем
#           выводом команд
#
# Рабочий каталог — dist-test-work рядом со скриптом; перед запуском он удаляется и создаётся
# заново, поэтому повторный запуск воспроизводит первый. Кэш uv выключен (UV_NO_CACHE=1), каждая
# команда работает с нуля. Вне bash используются только uname, rm, mkdir, cp, tar и sha256sum
# (удаление и создание каталога, копия uv без ruff и ty рядом, распаковка и проверка архива).

set -u

HERE=$(cd "$(dirname "$0")" && pwd) || exit 2
case "$(uname -m)" in
  x86_64) HOST=x86_64-unknown-linux-gnu ;;
  *) echo "Нет дистрибутива для $(uname -m): собран только x86_64-unknown-linux-gnu" >&2; exit 2 ;;
esac
TARGET=${1:-$HOST}

W="$HERE/dist-test-work"
rm -rf "$W"
if ! mkdir "$W"; then
  echo "Не удалось создать рабочий каталог $W" >&2
  exit 2
fi
LOG="$W/commands.log"
FAIL=0
# Рабочий каталог остаётся при провале или с KEEP=1 — для разбора commands.log; следующий
# запуск удалит его.
cleanup() {
  if [ "${KEEP:-0}" = 1 ] || [ "$FAIL" != 0 ]; then
    echo "Рабочий каталог: $W"
  else
    rm -rf "$W"
  fi
}
trap cleanup EXIT

# Настройки индекса и загрузок из окружения пользователя не должны влиять на проверку.
unset UV_INDEX UV_INDEX_URL UV_DEFAULT_INDEX UV_EXTRA_INDEX_URL UV_FIND_LINKS UV_NO_INDEX \
  UV_OFFLINE RUFF TY UV_ASTRAL_MIRROR_URL VIRTUAL_ENV UV_PYTHON
export UV_NO_CONFIG=1
# Без кэша: каждая команда работает так, как если бы запускалась первой.
export UV_NO_CACHE=1
export UV_PYTHON_INSTALL_DIR="$W/python"
export UV_TOOL_DIR="$W/tools" UV_TOOL_BIN_DIR="$W/toolbin"
if [ -n "${PYTHON:-}" ]; then
  if [ ! -x "$PYTHON" ]; then
    echo "Нет интерпретатора $PYTHON" >&2
    exit 2
  fi
  PATH=${PYTHON%/*}:$PATH
  export PATH
fi

if [ -n "${UV:-}" ]; then
  DIST=$(cd "$(dirname "$UV")" && pwd)
else
  ARCHIVE="$HERE/uv-$TARGET.tar.gz"
  if [ ! -f "$ARCHIVE" ]; then
    echo "Нет архива $ARCHIVE: положите его рядом со скриптом" >&2
    exit 2
  fi
  # Файл .sha256 рядом с архивом не обязателен, но если он есть, сумма по нему проверяется.
  if [ -f "$ARCHIVE.sha256" ] &&
    ! (cd "$HERE" && sha256sum -c "uv-$TARGET.tar.gz.sha256" > /dev/null 2>&1); then
    echo "Контрольная сумма $ARCHIVE не сошлась" >&2
    exit 2
  fi
  tar xzf "$ARCHIVE" -C "$W"
  DIST="$W/uv-$TARGET"
fi
uv() { "$DIST/uv" "$@"; }
uvx() { "$DIST/uvx" "$@"; }
DEMO="$W/demo"

PASS=0

# ok <подстрока в выводе или -> <команда...>      код 0 и подстрока в выводе
# refused <подстрока с отказом> <команда...>      ненулевой код и подстрока в выводе
# absent <подстрока> <команда...>                 код 0 и подстроки нет в выводе
# Для ok подстрока «-» означает, что вывод не проверяется. Полный вывод каждой команды
# пишется в commands.log.
_check() {
  local mode=$1 needle=$2 out code shown want_code want_present have_code have_present line
  local -a last
  shift 2
  out=$("$@" 2>&1); code=$?
  { printf '$ %s\n%s\n[код %s]\n\n' "$*" "$out" "$code"; } >> "$LOG"
  shown=$*
  shown=${shown//"$DIST"\//}
  shown=${shown//"$W"\//}
  case $mode in
    0 | 1) want_present=1 ;;
    2) want_present=0 ;;
  esac
  want_code=0
  [ "$mode" = 1 ] && want_code=1
  [ "$needle" = - ] && want_present=-
  have_code=0
  [ "$code" != 0 ] && have_code=1
  have_present=-
  if [ "$needle" != - ]; then
    have_present=0
    case $out in
      *"$needle"*) have_present=1 ;;
    esac
  fi
  if [ "$have_code" != "$want_code" ] || { [ "$want_present" != - ] && [ "$have_present" != "$want_present" ]; }; then
    FAIL=$((FAIL + 1))
    echo "  FAIL   $shown"
    if [ "$have_code" != "$want_code" ]; then
      [ "$want_code" = 0 ] && want_code=0 || want_code="не 0"
      echo "         код $code, ожидался ${want_code}"
    fi
    if [ "$have_present" = 0 ] && [ "$want_present" = 1 ]; then
      echo "         в выводе нет «${needle}»"
    elif [ "$have_present" = 1 ] && [ "$want_present" = 0 ]; then
      echo "         в выводе есть «${needle}»"
    fi
    last=()
    while IFS= read -r line; do
      last=("${last[@]:0}" "$line")
      if [ ${#last[@]} -gt 8 ]; then
        last=("${last[@]:1}")
      fi
    done <<< "$out"
    for line in "${last[@]:0}"; do
      echo "         | $line"
    done
  else
    PASS=$((PASS + 1))
    echo "  ok     $shown"
  fi
}
ok() { _check 0 "$@"; }
refused() { _check 1 "$@"; }
absent() { _check 2 "$@"; }

echo "uv: $DIST/uv, цель $TARGET"

echo "Дистрибутив"
ok "$TARGET" uv --version
ok "$TARGET" uvx --version
ok "ruff " "$DIST/ruff" --version
ok "ty " "$DIST/ty" --version
ok "Usage: uv" uv help
ok "uv " uv self version
refused "cannot update itself" uv self update --dry-run

echo "Мини-проекты (uv init)"
cd "$W" || exit 2
# --no-workspace: проект не присоединяется к рабочему пространству выше по дереву, например
# к репозиторию, если скрипт запускается из его каталога scripts/.
ok "Initialized project" uv init --vcs none --author-from none --no-workspace demo
cd "$DEMO" || exit 2
ok "as member of workspace" uv init --vcs none --author-from none --lib mylib
ok "as member of workspace" uv init --vcs none --author-from none --package cli
ok "Initialized script" uv init --script tool.py

echo "Проект"
ok "Resolved" uv add mylib
ok "Resolved" uv lock
ok - uv sync
ok "Hello from demo!" uv run demo
ok "Hello from mylib!" uv run python -c "import mylib; print(mylib.hello())"
ok "Hello from tool.py!" uv run tool.py
ok "mylib v" uv tree
ok "demo 0.1.0" uv version
ok - uv export
refused "has no default package index" uv add requests
ok - uv remove mylib
absent "mylib" uv pip list
ok "Successfully built" uv build --package mylib
refused "has no default publish URL" uv publish dist/*
refused "Auditing is not allowed" uv audit
ok "mylib" uv workspace list
printf 'x = 1;y = x+1\n' > ugly.py
ok "1 file reformatted" uv format
ok "already formatted" uv format --check
rm ugly.py
ok "All checks passed!" uv check

echo "pip и venv"
mkdir "$W/pip" && cd "$W/pip" || exit 2
ok "Creating virtual environment" uv venv
ok "Installed 1 package" uv pip install "$DEMO/dist/"mylib-*.whl
ok "mylib" uv pip list
ok "mylib" uv pip freeze
ok "All installed packages are compatible" uv pip check
ok "Uninstalled 1 package" uv pip uninstall mylib
refused "has no default package index" uv pip install requests

echo "tool и uvx"
cd "$W" || exit 2
ok "Installed 1 executable" uv tool install ./demo/cli
ok "Hello from cli!" ./toolbin/cli
ok "cli" uv tool list
ok "Hello from cli!" uvx --from ./demo/cli cli
ok "Uninstalled 1 executable" uv tool uninstall cli
refused "Auditing is not allowed" uv tool audit --all

echo "python"
ok - uv python find
ok "cpython-" uv python list
ok - uv python dir
refused "Python downloads are not allowed" uv python install 3.12

echo "cache"
ok - uv cache dir
ok - uv cache prune

echo "format и check без ruff и ty рядом с uv"
mkdir "$W/lonely" && cp "$DIST/uv" "$W/lonely/" || exit 2
cd "$W/pip" || exit 2
lonely() { PATH=/usr/bin:/bin "$W/lonely/uv" "$@"; }
refused 'cannot download `ruff`' lonely format --no-project
refused 'cannot download `ty`' lonely check --no-project

echo
echo "Прошло: $PASS, не прошло: $FAIL"
[ "$FAIL" = 0 ]
