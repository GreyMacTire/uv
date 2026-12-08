#!/bin/bash
# Дымовая проверка дистрибутива uv для Linux с внешними источниками: те же команды, что и
# dist-test-linux.sh,
# но пакеты берутся из настоящего индекса.
#
# Мини-проект создаётся `uv init`; зависимости (`requests`, `rich`, `flask`, `pytest`) uv
# скачивает из индекса и разрешает вместе с их деревом зависимостей. Нужен доступ к индексу.
#
#   scripts/dist-test-linux-online.sh [x86_64-unknown-linux-gnu]
#
# Без аргумента берётся архив из каталога самого скрипта: uv-<цель>.tar.gz нужно положить рядом со
# скриптом. Рядом с ним может лежать uv-<цель>.tar.gz.sha256: тогда контрольная сумма проверяется.
# Переменные окружения:
#   INDEX   адрес индекса, по умолчанию https://pypi.org/simple. Адрес передаётся командам uv
#           аргументом --default-index, как это делает сам пользователь; в этой сборке индекс
#           всегда задаётся явно, поэтому корпоративный индекс указывается здесь
#   UV      путь к установленному uv вместо архива — для проверки места установки
#   PYTHON  интерпретатор для окружений: его каталог ставится первым в PATH, uv находит его сам,
#           как и без подсказки, например PYTHON=/usr/bin/python3. Python должен быть установлен
#           на машине: эта сборка его не скачивает
#   KEEP=1  не удалять рабочий каталог: в нём остаются мини-проекты и commands.log со всем
#           выводом команд
#
# Рабочий каталог — dist-test-work рядом со скриптом; перед запуском он удаляется и создаётся
# заново, поэтому повторный запуск воспроизводит первый. Кэш uv выключен (UV_NO_CACHE=1), каждая
# команда разрешает и скачивает пакеты с нуля. Вне bash используются только uname, rm, mkdir, cp,
# tar и sha256sum (удаление и создание каталога, копия uv без ruff и ty рядом, распаковка и
# проверка архива).
#
# Запреты сборки проверяются и здесь: с настроенным индексом `audit`, `publish`, `python install`
# и `self update` должны отказать так же, как в dist-test.sh. Зависимости из git и по прямым
# адресам скрипт не проверяет.

set -u

HERE=$(cd "$(dirname "$0")" && pwd) || exit 2
case "$(uname -m)" in
  x86_64) HOST=x86_64-unknown-linux-gnu ;;
  *) echo "Нет дистрибутива для $(uname -m): собран только x86_64-unknown-linux-gnu" >&2; exit 2 ;;
esac
TARGET=${1:-$HOST}
INDEX=${INDEX:-https://pypi.org/simple}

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

# Всё берётся только из заданного индекса: он передаётся аргументом команды, поэтому настройки
# индекса и загрузок из окружения и конфигурации пользователя не должны влиять на проверку.
unset UV_INDEX UV_INDEX_URL UV_DEFAULT_INDEX UV_EXTRA_INDEX_URL UV_FIND_LINKS UV_NO_INDEX UV_OFFLINE RUFF TY \
  UV_ASTRAL_MIRROR_URL VIRTUAL_ENV UV_PYTHON
export UV_NO_CONFIG=1
# IDX подставляется командам, которые обращаются к индексу.
IDX=(--default-index "$INDEX")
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

echo "uv: $DIST/uv, цель $TARGET, индекс $INDEX"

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
ok "Initialized script" uv init --script tool.py

echo "Проект: пакеты из индекса"
ok "Resolved" uv add mylib
ok "Resolved" uv add requests rich "${IDX[@]}"
ok "Installed" uv add --dev pytest "${IDX[@]}"
ok "Resolved" uv lock "${IDX[@]}"
ok - uv sync "${IDX[@]}"
ok "requests " uv run "${IDX[@]}" python -c "import requests; print('requests', requests.__version__)"
ok "rich " uv run "${IDX[@]}" python -c "from importlib.metadata import version; print('rich', version('rich'))"
ok "urllib3" uv run "${IDX[@]}" python -c "import urllib3; print('urllib3', urllib3.__version__)"
mkdir tests && printf 'import demo\n\n\ndef test_demo() -> None:\n    assert demo.main() is None\n' > tests/test_demo.py
ok "1 passed" uv run "${IDX[@]}" pytest
printf 'import rich\n\nrich.print("[bold]Hello from tool.py![/]")\n' > tool.py
ok "Resolved" uv add --script tool.py rich "${IDX[@]}"
ok - uv run "${IDX[@]}" tool.py
ok "requests v" uv tree "${IDX[@]}"
ok "demo 0.1.0" uv version
ok "requests==" uv export "${IDX[@]}"
ok - uv remove requests "${IDX[@]}"
absent "requests" uv pip list
ok "Successfully built" uv build --package mylib
refused "has no default publish URL" uv publish dist/*
refused "Auditing is not allowed" uv audit
ok "mylib" uv workspace list
printf 'x = 1;y = x+1\n' > ugly.py
ok "1 file reformatted" uv format
ok "already formatted" uv format --check
rm ugly.py
ok "All checks passed!" uv check "${IDX[@]}"

echo "pip и venv: пакеты из индекса"
mkdir "$W/pip" && cd "$W/pip" || exit 2
ok "Creating virtual environment" uv venv
ok "Installed" uv pip install flask "${IDX[@]}"
ok "flask" uv pip list
ok "flask==" uv pip freeze
ok "All installed packages are compatible" uv pip check
printf 'requests\n' > requirements.in
ok - uv pip compile requirements.in -o requirements.txt "${IDX[@]}"
ok "requests==" uv pip compile requirements.in --no-annotate --no-header "${IDX[@]}"
ok "Installed" uv pip sync requirements.txt "${IDX[@]}"
absent "flask" uv pip list
ok "Uninstalled" uv pip uninstall requests

echo "tool и uvx: пакеты из индекса"
cd "$W" || exit 2
ok "Installed 1 executable" uv tool install flask "${IDX[@]}"
ok "Flask " ./toolbin/flask --version
ok "flask" uv tool list
ok "Flask " uvx "${IDX[@]}" flask --version
ok "Uninstalled 1 executable" uv tool uninstall flask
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
