# Дымовая проверка дистрибутива uv для Windows с внешними источниками: те же команды, что и
# dist-test-windows.ps1, но пакеты берутся из настоящего индекса.
#
# Мини-проект создаётся `uv init`; зависимости (`requests`, `rich`, `flask`, `pytest`) uv
# скачивает из индекса и разрешает вместе с их деревом зависимостей. Нужен доступ к индексу.
#
#   powershell -ExecutionPolicy Bypass -File scripts/dist-test-windows-online.ps1
#     [x86_64-pc-windows-msvc]
#
# Без аргумента берётся архив из каталога самого скрипта: uv-<цель>.zip нужно положить рядом со
# скриптом. Рядом с ним может лежать uv-<цель>.zip.sha256: тогда контрольная сумма проверяется.
# Переменные окружения:
#   INDEX   адрес индекса, по умолчанию https://pypi.org/simple. Адрес передаётся командам uv
#           аргументом --default-index, как это делает сам пользователь; в этой сборке индекс
#           всегда задаётся явно, поэтому корпоративный индекс указывается здесь
#   UV      путь к установленному uv.exe вместо архива — для проверки места установки
#   PYTHON  интерпретатор для окружений (python.exe): его каталог ставится первым в PATH, uv
#           находит его сам, как и без подсказки. Python должен быть установлен на машине: эта
#           сборка его не скачивает
#   KEEP=1  не удалять рабочий каталог: в нём остаются мини-проекты и commands.log со всем
#           выводом команд
#
# Рабочий каталог — dist-test-work рядом со скриптом; перед запуском он удаляется и создаётся
# заново, поэтому повторный запуск воспроизводит первый. Кэш uv выключен (UV_NO_CACHE=1), каждая
# команда разрешает и скачивает пакеты с нуля. Достаточно Windows PowerShell 5.1, который входит
# в Windows: архив распаковывается и проверяется его средствами, без tar и 7z.
#
# Запреты сборки проверяются и здесь: с настроенным индексом `audit`, `publish`, `python install`
# и `self update` должны отказать так же, как в dist-test-windows.ps1. Зависимости из git и по
# прямым адресам скрипт не проверяет.
#
# Файл хранится в UTF-8 с BOM: без BOM Windows PowerShell 5.1 читает кириллицу в кодировке ANSI.

param(
    [string] $Target
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Here = $PSScriptRoot
$Work = Join-Path $Here 'dist-test-work'
$Log = Join-Path $Work 'commands.log'
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$Pass = 0
$Fail = 0
$Location = Get-Location
$ConsoleEncoding = [Console]::OutputEncoding
# Переменные, которые скрипт убирает ($Inherited) или задаёт ($Assigned). В интерактивном сеансе
# PowerShell скрипт выполняется в том же процессе, поэтому прежние значения возвращаются при
# выходе, как и текущий каталог и кодировка консоли.
$Inherited = @(
    'UV_INDEX', 'UV_INDEX_URL', 'UV_DEFAULT_INDEX', 'UV_EXTRA_INDEX_URL', 'UV_FIND_LINKS'
    'UV_NO_INDEX', 'UV_OFFLINE', 'RUFF', 'TY', 'UV_ASTRAL_MIRROR_URL', 'VIRTUAL_ENV', 'UV_PYTHON'
)
$Assigned = @(
    'UV_NO_CONFIG', 'UV_NO_CACHE', 'UV_PYTHON_INSTALL_DIR', 'UV_TOOL_DIR', 'UV_TOOL_BIN_DIR', 'PATH'
)
$Saved = @{}
foreach ($name in $Inherited + $Assigned) {
    $Saved[$name] = [Environment]::GetEnvironmentVariable($name)
}

# abort <сообщение>   проверка не началась: сообщение в stderr, код выхода 2
function abort {
    [Console]::Error.WriteLine($args[0])
    exit 2
}

try {
    # uv пишет вывод в UTF-8, а Windows PowerShell читает вывод внешних команд в кодировке
    # консоли (866 или 1251): без переключения commands.log искажается.
    [Console]::OutputEncoding = $Utf8

    if (-not $Target) {
        if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') { $Target = 'x86_64-pc-windows-msvc' }
        else {
            abort ("Нет дистрибутива для $env:PROCESSOR_ARCHITECTURE: " +
                "собран только x86_64-pc-windows-msvc")
        }
    }
    $Index = if ($env:INDEX) { $env:INDEX } else { 'https://pypi.org/simple' }

    if (Test-Path -LiteralPath $Work) {
        Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction Continue
    }
    New-Item -ItemType Directory -Path $Work -ErrorAction SilentlyContinue | Out-Null
    if (-not (Test-Path -LiteralPath $Work -PathType Container)) {
        abort "Не удалось создать рабочий каталог $Work"
    }

    # Всё берётся только из заданного индекса: он передаётся аргументом команды, поэтому настройки
    # индекса и загрузок из окружения и конфигурации пользователя не должны влиять на проверку.
    foreach ($name in $Inherited) { [Environment]::SetEnvironmentVariable($name, $null) }
    $env:UV_NO_CONFIG = '1'
    # IDX подставляется командам, которые обращаются к индексу.
    $Idx = @('--default-index', $Index)
    # Без кэша: каждая команда работает так, как если бы запускалась первой.
    $env:UV_NO_CACHE = '1'
    $env:UV_PYTHON_INSTALL_DIR = Join-Path $Work 'python'
    $env:UV_TOOL_DIR = Join-Path $Work 'tools'
    $env:UV_TOOL_BIN_DIR = Join-Path $Work 'toolbin'
    if ($env:PYTHON) {
        if (-not (Test-Path -LiteralPath $env:PYTHON -PathType Leaf)) {
            abort "Нет интерпретатора $env:PYTHON"
        }
        $env:PATH = "$(Split-Path -Parent $env:PYTHON);$env:PATH"
    }

    if ($env:UV) {
        $Dist = Split-Path -Parent (Resolve-Path -LiteralPath $env:UV).Path
    } else {
        $Archive = Join-Path $Here "uv-$Target.zip"
        if (-not (Test-Path -LiteralPath $Archive -PathType Leaf)) {
            abort "Нет архива ${Archive}: положите его рядом со скриптом"
        }
        # Файл .sha256 рядом с архивом не обязателен, но если он есть, сумма по нему проверяется.
        # В файле одна строка sha256sum: сумма, пробелы или « *», затем имя файла.
        if (Test-Path -LiteralPath "$Archive.sha256" -PathType Leaf) {
            $expected = ((Get-Content -LiteralPath "$Archive.sha256" -Raw).Trim() -split '\s+')[0]
            if ((Get-FileHash -LiteralPath $Archive -Algorithm SHA256).Hash -ne $expected) {
                abort "Контрольная сумма $Archive не сошлась"
            }
        }
        # В zip-архиве исполняемые файлы лежат в корне, без каталога: они распаковываются в
        # uv-<цель> внутри рабочего каталога, чтобы ruff и ty лежали рядом с uv, как в tar-архивах.
        $Dist = Join-Path $Work "uv-$Target"
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($Archive, $Dist)
    }
    function uv { & "$Dist\uv.exe" @args }
    function uvx { & "$Dist\uvx.exe" @args }
    # save <файл> <строка>...   записывает строки с LF и переводом после последней, как printf.
    # Файлы проекта uv пишет с LF: файл с CRLF после `uv add --script` получает смешанные переводы
    # строк, и `uv format` переписывает его.
    function save($Path, $Lines) {
        [System.IO.File]::WriteAllText($Path, ($Lines -join "`n") + "`n")
    }
    $Demo = Join-Path $Work 'demo'

    # ok <подстрока в выводе или -> <команда...>      код 0 и подстрока в выводе
    # refused <подстрока с отказом> <команда...>      ненулевой код и подстрока в выводе
    # absent <подстрока> <команда...>                 код 0 и подстроки нет в выводе
    # Для ok подстрока «-» означает, что вывод не проверяется. Полный вывод каждой команды
    # пишется в commands.log.
    function _check {
        $mode = $args[0]
        $needle = $args[1]
        $command = @($args | Select-Object -Skip 2)
        $arguments = @($command | Select-Object -Skip 1)
        # Строки stderr попадают в поток ошибок: с «Stop» первая из них остановила бы скрипт.
        $ErrorActionPreference = 'Continue'
        try {
            # Текст строки stderr лежит в сообщении исключения записи: приведение самой записи
            # к строке добавляет к пустой строке «System.Management.Automation.RemoteException».
            $out = @(& $command[0] @arguments 2>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message }
                else { $_ }
            })
            $code = $LASTEXITCODE
        } catch {
            # Команду запустить не удалось, например нет исполняемого файла: как в bash, код 127.
            $out = @($_.Exception.Message)
            $code = 127
        }
        $text = $out -join "`n"
        $entry = "`$ $($command -join ' ')`n$text`n[код $code]`n`n"
        [System.IO.File]::AppendAllText($Log, $entry, $Utf8)
        $shown = ($command -join ' ').Replace("$Dist\", '').Replace("$Work\", '')
        $wantPresent = 1
        if ($mode -eq 2) { $wantPresent = 0 }
        if ($needle -eq '-') { $wantPresent = '-' }
        $wantCode = 0
        if ($mode -eq 1) { $wantCode = 1 }
        $haveCode = 0
        if ($code -ne 0) { $haveCode = 1 }
        $havePresent = '-'
        if ($needle -ne '-') {
            $havePresent = 0
            if ($text.Contains($needle)) { $havePresent = 1 }
        }
        $wrongCode = $haveCode -ne $wantCode
        $wrongText = $wantPresent -ne '-' -and $havePresent -ne $wantPresent
        if ($wrongCode -or $wrongText) {
            $script:Fail++
            Write-Host "  FAIL   $shown"
            if ($wrongCode) {
                if ($wantCode -ne 0) { $wantCode = 'не 0' }
                Write-Host "         код $code, ожидался $wantCode"
            }
            if ($havePresent -eq 0 -and $wantPresent -eq 1) {
                Write-Host "         в выводе нет «$needle»"
            } elseif ($havePresent -eq 1 -and $wantPresent -eq 0) {
                Write-Host "         в выводе есть «$needle»"
            }
            $out | Select-Object -Last 8 | ForEach-Object { Write-Host "         | $_" }
        } else {
            $script:Pass++
            Write-Host "  ok     $shown"
        }
    }
    function ok { _check 0 @args }
    function refused { _check 1 @args }
    function absent { _check 2 @args }

    Write-Host "uv: $Dist\uv.exe, цель $Target, индекс $Index"

    Write-Host 'Дистрибутив'
    ok "$Target" uv --version
    ok "$Target" uvx --version
    ok 'ruff ' "$Dist\ruff.exe" --version
    ok 'ty ' "$Dist\ty.exe" --version
    ok 'Usage: uv' uv help
    ok 'uv ' uv self version
    refused 'cannot update itself' uv self update --dry-run

    Write-Host 'Мини-проекты (uv init)'
    Set-Location $Work
    # --no-workspace: проект не присоединяется к рабочему пространству выше по дереву, например
    # к репозиторию, если скрипт запускается из его каталога scripts/.
    ok 'Initialized project' uv init --vcs none --author-from none --no-workspace demo
    Set-Location $Demo
    ok 'as member of workspace' uv init --vcs none --author-from none --lib mylib
    ok 'Initialized script' uv init --script tool.py

    Write-Host 'Проект: пакеты из индекса'
    ok 'Resolved' uv add mylib
    ok 'Resolved' uv add requests rich @Idx
    ok 'Installed' uv add --dev pytest @Idx
    ok 'Resolved' uv lock @Idx
    ok - uv sync @Idx
    ok 'requests ' uv run @Idx python -c "import requests; print('requests', requests.__version__)"
    ok 'rich ' uv run @Idx python -c `
        "from importlib.metadata import version; print('rich', version('rich'))"
    ok 'urllib3' uv run @Idx python -c "import urllib3; print('urllib3', urllib3.__version__)"
    New-Item -ItemType Directory -Path "$Demo\tests" | Out-Null
    $test = 'import demo', '', '', 'def test_demo() -> None:', '    assert demo.main() is None'
    save "$Demo\tests\test_demo.py" $test
    ok '1 passed' uv run @Idx pytest
    save "$Demo\tool.py" 'import rich', '', 'rich.print("[bold]Hello from tool.py![/]")'
    ok 'Resolved' uv add --script tool.py rich @Idx
    ok - uv run @Idx tool.py
    ok 'requests v' uv tree @Idx
    ok 'demo 0.1.0' uv version
    ok 'requests==' uv export @Idx
    ok - uv remove requests @Idx
    absent 'requests' uv pip list
    ok 'Successfully built' uv build --package mylib
    # PowerShell не раскрывает «dist/*» в аргументах внешней команды: файлы перечисляет скрипт.
    $built = @(Get-ChildItem -Path "$Demo\dist" | Select-Object -ExpandProperty FullName)
    refused 'has no default publish URL' uv publish @built
    refused 'Auditing is not allowed' uv audit
    ok 'mylib' uv workspace list
    save "$Demo\ugly.py" 'x = 1;y = x+1'
    ok '1 file reformatted' uv format
    ok 'already formatted' uv format --check
    Remove-Item -LiteralPath "$Demo\ugly.py"
    ok 'All checks passed!' uv check @Idx

    Write-Host 'pip и venv: пакеты из индекса'
    New-Item -ItemType Directory -Path "$Work\pip" | Out-Null
    Set-Location "$Work\pip"
    ok 'Creating virtual environment' uv venv
    ok 'Installed' uv pip install flask @Idx
    ok 'flask' uv pip list
    ok 'flask==' uv pip freeze
    ok 'All installed packages are compatible' uv pip check
    save "$Work\pip\requirements.in" 'requests'
    ok - uv pip compile requirements.in -o requirements.txt @Idx
    ok 'requests==' uv pip compile requirements.in --no-annotate --no-header @Idx
    ok 'Installed' uv pip sync requirements.txt @Idx
    absent 'flask' uv pip list
    ok 'Uninstalled' uv pip uninstall requests

    Write-Host 'tool и uvx: пакеты из индекса'
    Set-Location $Work
    ok 'Installed 1 executable' uv tool install flask @Idx
    ok 'Flask ' "$Work\toolbin\flask.exe" --version
    ok 'flask' uv tool list
    ok 'Flask ' uvx @Idx flask --version
    ok 'Uninstalled 1 executable' uv tool uninstall flask
    refused 'Auditing is not allowed' uv tool audit --all

    Write-Host 'python'
    ok - uv python find
    ok 'cpython-' uv python list
    ok - uv python dir
    refused 'Python downloads are not allowed' uv python install 3.12

    Write-Host 'cache'
    ok - uv cache dir
    ok - uv cache prune

    Write-Host 'format и check без ruff и ty рядом с uv'
    New-Item -ItemType Directory -Path "$Work\lonely" | Out-Null
    Copy-Item -LiteralPath "$Dist\uv.exe" -Destination "$Work\lonely"
    Set-Location "$Work\pip"
    function lonely { & "$Work\lonely\uv.exe" @args }
    # В PATH остаются только системные каталоги: ruff и ty в нём нет.
    $systemPath = $env:PATH
    $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
    try {
        refused 'cannot download `ruff`' lonely format --no-project
        refused 'cannot download `ty`' lonely check --no-project
    } finally {
        $env:PATH = $systemPath
    }

    Write-Host ''
    Write-Host "Прошло: $Pass, не прошло: $Fail"
    if ($Fail -ne 0) { exit 1 }
    exit 0
}
finally {
    # Каталог не удалить, пока в нём находится сеанс: прежний каталог возвращается до удаления.
    Set-Location $Location
    foreach ($name in $Inherited + $Assigned) {
        [Environment]::SetEnvironmentVariable($name, $Saved[$name])
    }
    # Рабочий каталог остаётся при провале или с KEEP=1 — для разбора commands.log; следующий
    # запуск удалит его.
    if ($env:KEEP -eq '1' -or $Fail -ne 0) { Write-Host "Рабочий каталог: $Work" }
    else { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction Continue }
    [Console]::OutputEncoding = $ConsoleEncoding
}
