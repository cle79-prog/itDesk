<#
.SYNOPSIS
    Применяет настройки сервера, брендинг itDesk, компактный размер окна,
    отключение проверок обновлений и улучшения UX к исходникам RustDesk перед сборкой.
.DESCRIPTION
    Вызывается автоматически из .github/workflows/build-client.yml.
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$RustDeskDir,
    [Parameter(Mandatory = $true)]
    [string]$RepoDir,
    [Parameter(Mandatory = $true)]
    [string]$ServerDomain,
    [Parameter(Mandatory = $true)]
    [string]$PubKey,
    [string]$AppName = "itDesk"
)

$ErrorActionPreference = "Stop"

# 1. Подмена иконки и логотипа itDesk во всех местах Windows-сборки
$customIcon = Join-Path $RepoDir "client\assets\icon.ico"
if (Test-Path $customIcon) {
    Copy-Item $customIcon (Join-Path $RustDeskDir "res\icon.ico") -Force
    Copy-Item $customIcon (Join-Path $RustDeskDir "flutter\windows\runner\resources\app_icon.ico") -Force
    $trayIcon = Join-Path $RustDeskDir "res\tray-icon.ico"
    if (Test-Path $trayIcon) {
        Copy-Item $customIcon $trayIcon -Force
    }
    Write-Host "Применена иконка itDesk: $customIcon"
}

$customLogo = Join-Path $RepoDir "client\assets\logo.png"
if (Test-Path $customLogo) {
    $resDir = Join-Path $RustDeskDir "res"
    if (Test-Path $resDir) {
        Copy-Item $customLogo (Join-Path $resDir "icon.png") -Force
    }
    $assetsDir = Join-Path $RustDeskDir "flutter\assets"
    New-Item -ItemType Directory -Force -Path $assetsDir | Out-Null
    foreach ($name in @("itdesk_logo.png", "icon.png", "logo.png", "logo_light.png", "logo_dark.png")) {
        Copy-Item $customLogo (Join-Path $assetsDir $name) -Force
    }
    Write-Host "Скопирован логотип itDesk во все ассеты res/ и flutter/assets/"
}

# 2. Вшивание APP_NAME = "itDesk", адреса сервера и публичного ключа в libs/hbb_common/src/config.rs
$configFile = Join-Path $RustDeskDir "libs\hbb_common\src\config.rs"
if (-not (Test-Path $configFile)) {
    throw "Не найден файл конфигурации RustDesk: $configFile"
}
$configContent = Get-Content $configFile -Raw -Encoding UTF8

$appNamePattern = 'pub static ref APP_NAME: RwLock<String> = RwLock::new\("RustDesk"\.to_owned\(\)\);'
if ($configContent -notmatch $appNamePattern) {
    throw "Не найден якорь APP_NAME в $configFile"
}
$configContent = $configContent -replace $appNamePattern, "pub static ref APP_NAME: RwLock<String> = RwLock::new(`"$AppName`".to_owned());"
$configContent = $configContent -replace 'pub const RENDEZVOUS_SERVERS: &\[&str\] = &\[.*?\];', "pub const RENDEZVOUS_SERVERS: &[&str] = &[`"$ServerDomain`"];"
$configContent = $configContent -replace 'pub const RS_PUB_KEY: &str = ".*?";', "pub const RS_PUB_KEY: &str = `"$PubKey`";"
Set-Content -Path $configFile -Value $configContent -Encoding UTF8
Write-Host "Вшиты APP_NAME ($AppName), RENDEZVOUS_SERVERS ($ServerDomain) и RS_PUB_KEY в $configFile"

# 3. Полное отключение проверки обновлений и направление API на https://$ServerDomain
$commonFile = Join-Path $RustDeskDir "src\common.rs"
if (-not (Test-Path $commonFile)) {
    throw "Не найден файл: $commonFile"
}
$commonContent = Get-Content $commonFile -Raw -Encoding UTF8

$checkUpdatePattern = '(?s)pub fn check_software_update\(\) \{.*?\n\}'
if ($commonContent -notmatch $checkUpdatePattern) {
    throw "Не найден блок check_software_update() в $commonFile"
}
$commonContent = [regex]::Replace($commonContent, $checkUpdatePattern, "pub fn check_software_update() {}", 1)

$doCheckUpdatePattern = '(?s)pub async fn do_check_software_update\(\) -> hbb_common::ResultType<\(\)> \{.*?\n\}'
if ($commonContent -notmatch $doCheckUpdatePattern) {
    throw "Не найден блок do_check_software_update() в $commonFile"
}
$commonContent = [regex]::Replace($commonContent, $doCheckUpdatePattern, "pub async fn do_check_software_update() -> hbb_common::ResultType<()> { Ok(()) }", 1)

$apiServerPattern = '(?s)fn get_api_server_\(api: String, custom: String\) -> String \{.*?\n    "https://admin\.rustdesk\.com"\.to_owned\(\)\r?\n\}'
if ($commonContent -notmatch $apiServerPattern) {
    throw "Не найден блок get_api_server_() в $commonFile"
}
$apiServerImpl = @"
fn get_api_server_(api: String, _custom: String) -> String {
    #[cfg(windows)]
    if let Ok(lic) = crate::platform::windows::get_license_from_exe_name() {
        if !lic.api.is_empty() {
            return lic.api.clone();
        }
    }
    if !api.is_empty() {
        return api.to_owned();
    }
    "https://$ServerDomain".to_owned()
}
"@
$commonContent = [regex]::Replace($commonContent, $apiServerPattern, $apiServerImpl, 1)
Set-Content -Path $commonFile -Value $commonContent -Encoding UTF8
Write-Host "Отключена проверка обновлений и настроен API fallback https://$ServerDomain в $commonFile"

# 4. Замена видимых упоминаний RustDesk -> itDesk и компактное окно (680x460)
$tabbarFile = Join-Path $RustDeskDir "flutter\lib\desktop\widgets\tabbar_widget.dart"
if (Test-Path $tabbarFile) {
    $tb = Get-Content $tabbarFile -Raw -Encoding UTF8
    $tb = $tb -replace '"RustDesk"', "`"$AppName`""
    Set-Content -Path $tabbarFile -Value $tb -Encoding UTF8
    Write-Host "Обновлен заголовок вкладки в $tabbarFile"
}

$mainCppFile = Join-Path $RustDeskDir "flutter\windows\runner\main.cpp"
if (Test-Path $mainCppFile) {
    $mc = Get-Content $mainCppFile -Raw -Encoding UTF8
    $mc = $mc -replace 'L"RustDesk"', "L`"$AppName`""
    $mc = $mc -replace 'Win32Window::Size size\(800u, 600u\);', 'Win32Window::Size size(680u, 460u);'
    Set-Content -Path $mainCppFile -Value $mc -Encoding UTF8
    Write-Host "Обновлено имя окна и компактный размер (680x460) в $mainCppFile"
}

$runnerRcFile = Join-Path $RustDeskDir "flutter\windows\runner\Runner.rc"
if (Test-Path $runnerRcFile) {
    $rc = Get-Content $runnerRcFile -Raw -Encoding UTF8
    $rc = $rc -replace '"Purslane Tech Pte\. Ltd\."', '"it512.ru"'
    $rc = $rc -replace '"RustDesk Remote Desktop"', "`"$AppName Remote Desktop`""
    $rc = $rc -replace 'VALUE "ProductName", "RustDesk"', "VALUE `"ProductName`", `"$AppName`""
    Set-Content -Path $runnerRcFile -Value $rc -Encoding UTF8
    Write-Host "Обновлены метаданные Windows в $runnerRcFile"
}

foreach ($langRel in @("src\lang\ru.rs", "src\lang\en.rs")) {
    $langFile = Join-Path $RustDeskDir $langRel
    if (Test-Path $langFile) {
        $lc = Get-Content $langFile -Raw -Encoding UTF8
        $lc = [regex]::Replace($lc, '(\("(?:[^"\\]|\\.)*",\s*")((?:[^"\\]|\\.)*)("\))', {
            param($m)
            $val = $m.Groups[2].Value -replace 'RustDesk', $AppName
            return $m.Groups[1].Value + $val + $m.Groups[3].Value
        })
        $lc = $lc -replace "`"Основано на $AppName`"", "`"$AppName`""
        Set-Content -Path $langFile -Value $lc -Encoding UTF8
        Write-Host "Обновлен языковой файл: $langFile"
    }
}

# 5. Чистая компактная шапка itDesk + удаление стандартного лого/баннера RustDesk
$homePageFile = Join-Path $RustDeskDir "flutter\lib\desktop\pages\desktop_home_page.dart"
if (-not (Test-Path $homePageFile)) {
    throw "Не найден файл интерфейса: $homePageFile"
}

$dartContent = Get-Content $homePageFile -Raw -Encoding UTF8
$targetAnchor = "final children = <Widget>["

if ($dartContent -notmatch [regex]::Escape($targetAnchor)) {
    throw "Не найден якорь '$targetAnchor' в $homePageFile"
}

$dartContent = $dartContent -replace 'child:\s*loadPowered\(context\),', 'child: const SizedBox.shrink(),'
$dartContent = $dartContent -replace 'child:\s*loadLogo\(\),', 'child: const SizedBox.shrink(),'

$headerCall = @"
final children = <Widget>[
      buildBrandHeader(context),
"@

$headerWidgetMethod = @"

  Widget buildBrandHeader(BuildContext context) {
    final theme = Theme.of(context);
    final showInstallBtn =
        isWindows && !bind.isDisableInstallation() && !bind.mainIsInstalled();
    final showSetPwdBtn = !bind.isOutgoingOnly() && !isChangePermanentPasswordDisabled();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 16, 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Image.asset(
            'assets/itdesk_logo.png',
            width: 30,
            height: 30,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
          Text(
            '$AppName',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          if (showInstallBtn)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => bind.mainGotoInstall(),
              icon: const Icon(Icons.install_desktop_rounded, size: 15),
              label: const Text('Служба', style: TextStyle(fontSize: 12)),
            ),
          if (showSetPwdBtn)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => setPasswordDialog(),
              icon: const Icon(Icons.password_rounded, size: 15),
              label: const Text('Пароль', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
"@

$regexAnchor = [regex]::new([regex]::Escape($targetAnchor))
$dartContent = $regexAnchor.Replace($dartContent, $headerCall, 1)

$tipAnchor = "  buildTip(BuildContext context) {"
if ($dartContent -notmatch [regex]::Escape($tipAnchor)) {
    throw "Не найден якорь '$tipAnchor' в $homePageFile"
}
$regexTip = [regex]::new([regex]::Escape($tipAnchor))
$dartContent = $regexTip.Replace($dartContent, ($headerWidgetMethod + "`n`n" + $tipAnchor), 1)

# Обязательный сложный постоянный пароль (UI): >=12 символов, заглавная, строчная, цифра, спецсимвол
$weakRulesPattern = '(?s)// SpecialCharacterValidationRule\(\),\s*MinCharactersValidationRule\(8\),'
if ($dartContent -notmatch $weakRulesPattern) {
    throw "Не найден блок rules в setPasswordDialog ($homePageFile)"
}
$strongRules = @"
SpecialCharacterValidationRule(),
    MinCharactersValidationRule(12),
"@
$dartContent = [regex]::Replace($dartContent, $weakRulesPattern, $strongRules, 1)

$pwdTitleAnchor = "Text(translate(`"Set Password`")).paddingOnly(left: 10),"
if ($dartContent -match [regex]::Escape($pwdTitleAnchor)) {
    $dartContent = $dartContent -replace [regex]::Escape($pwdTitleAnchor), "Text('Постоянный пароль (от 12 симв., A-Z, a-z, 0-9, спецсимвол)').paddingOnly(left: 10),"
}

Set-Content -Path $homePageFile -Value $dartContent -Encoding UTF8
Write-Host "Добавлена компактная шапка $AppName (кнопки Служба/Пароль) и обязательный сложный пароль в $homePageFile"

# 5b. Проверка сложности постоянного пароля в ядре Rust (src/ui_interface.rs)
$uiInterfaceFile = Join-Path $RustDeskDir "src\ui_interface.rs"
if (Test-Path $uiInterfaceFile) {
    $uiContent = Get-Content $uiInterfaceFile -Raw -Encoding UTF8
    $setPwdAnchor = 'pub fn set_permanent_password_with_result(password: String) -> bool {'
    if ($uiContent -notmatch [regex]::Escape($setPwdAnchor)) {
        throw "Не найден якорь set_permanent_password_with_result в $uiInterfaceFile"
    }
    $strongPwdGuard = @'
pub fn set_permanent_password_with_result(password: String) -> bool {
    if !password.is_empty() {
        let len_ok = password.chars().count() >= 12;
        let has_upper = password.chars().any(|c| c.is_uppercase());
        let has_lower = password.chars().any(|c| c.is_lowercase());
        let has_digit = password.chars().any(|c| c.is_ascii_digit());
        let has_special = password.chars().any(|c| "!@#$%^&*(),.?\":{}|<>_-+=[]\\/;~`'".contains(c));
        if !(len_ok && has_upper && has_lower && has_digit && has_special) {
            log::warn!("itDesk: rejected weak permanent password");
            return false;
        }
    }
'@
    $uiContent = [regex]::new([regex]::Escape($setPwdAnchor)).Replace($uiContent, $strongPwdGuard, 1)
    Set-Content -Path $uiInterfaceFile -Value $uiContent -Encoding UTF8
    Write-Host "Добавлена проверка сложного пароля в ядро Rust ($uiInterfaceFile)"
}

# 6. Приоритет локальной мыши на Windows (перехват управления на 2 сек при движении локальной мыши)
$inputServiceFile = Join-Path $RustDeskDir "src\server\input_service.rs"
if (Test-Path $inputServiceFile) {
    $isContent = Get-Content $inputServiceFile -Raw -Encoding UTF8
    $activeMousePattern = '(?s)fn active_mouse_\(_conn: i32\) -> bool \{\s*true\s*/\*.*?\*/\s*\}'
    if ($isContent -notmatch $activeMousePattern) {
        throw "Не найден блок active_mouse_ в $inputServiceFile"
    }
    $localPriorityImpl = @'
lazy_static::lazy_static! {
    static ref LOCAL_MOUSE_PRIORITY_STATE: Mutex<(Option<Instant>, (i32, i32))> =
        Mutex::new((None, (INVALID_CURSOR_POS, INVALID_CURSOR_POS)));
}

// Приоритет локальной мыши на Windows: если владелец ПК сдвинул мышь,
// удалённый ввод ставится на паузу на 2 секунды (как в AnyDesk).
fn active_mouse_(conn: i32) -> bool {
    #[cfg(not(target_os = "windows"))]
    {
        let _ = conn;
        return true;
    }

    #[cfg(target_os = "windows")]
    {
        const LOCAL_PRIORITY_MS: u64 = 2000;
        const DETECT_DISTANCE_PX: i32 = 30;
        const KEEP_ALIVE_DISTANCE_PX: i32 = 5;

        let cur = match crate::get_cursor_pos() {
            Some(pos) => pos,
            None => return true,
        };

        let now = Instant::now();
        let mut state = LOCAL_MOUSE_PRIORITY_STATE.lock().unwrap();

        if let Some(until) = state.0 {
            if now < until {
                let (lx, ly) = state.1;
                if (cur.0 - lx).abs() > KEEP_ALIVE_DISTANCE_PX
                    || (cur.1 - ly).abs() > KEEP_ALIVE_DISTANCE_PX
                {
                    state.0 = Some(now + Duration::from_millis(LOCAL_PRIORITY_MS));
                    state.1 = cur;
                }
                return false;
            } else {
                state.0 = None;
                let mut peer_lock = LATEST_PEER_INPUT_CURSOR.lock().unwrap();
                peer_lock.time = 0;
                return true;
            }
        }

        let peer = *LATEST_PEER_INPUT_CURSOR.lock().unwrap();
        if peer.conn == conn && peer.time > 0 && (get_time() - peer.time) < 1500 {
            if (cur.0 - peer.x).abs() > DETECT_DISTANCE_PX
                || (cur.1 - peer.y).abs() > DETECT_DISTANCE_PX
            {
                state.0 = Some(now + Duration::from_millis(LOCAL_PRIORITY_MS));
                state.1 = cur;
                return false;
            }
        }

        true
    }
}
'@
    $isContent = [regex]::Replace($isContent, $activeMousePattern, $localPriorityImpl, 1)
    Set-Content -Path $inputServiceFile -Value $isContent -Encoding UTF8
    Write-Host "Включён приоритет локальной мыши (2 сек) в $inputServiceFile"
}

# 7. Увеличение таймаута подтверждения "Переключить стороны" (Switch Sides) с 10 до 60 секунд
#    + серверная проверка белого/чёрного списка ID, срока действия и лимитов времени (сеанс / сутки)
$connFile = Join-Path $RustDeskDir "src\server\connection.rs"
if (Test-Path $connFile) {
    $cc = Get-Content $connFile -Raw -Encoding UTF8
    $cc = $cc -replace 'const SWITCH_SIDES_UUID_TTL: Duration = Duration::from_secs\(10\);', 'const SWITCH_SIDES_UUID_TTL: Duration = Duration::from_secs(60);'

    $deadlineMapAnchor = 'static ref SWITCH_SIDES_UUID:'
    if ($cc -notmatch [regex]::Escape($deadlineMapAnchor)) {
        throw "Не найден якорь '$deadlineMapAnchor' в $connFile"
    }
    $deadlineMapDef = @"
static ref ITDESK_SESSION_DEADLINES: Arc<Mutex<HashMap<i32, Instant>>> = Default::default();
    static ref SWITCH_SIDES_UUID:
"@
    $cc = [regex]::new([regex]::Escape($deadlineMapAnchor)).Replace($cc, $deadlineMapDef, 1)

    $wlAnchor = '    async fn check_id_whitelist(&mut self) -> bool {'
    if ($cc -notmatch [regex]::Escape($wlAnchor)) {
        throw "Не найден якорь check_id_whitelist в $connFile"
    }
    $helperMethod = @"
    async fn check_itdesk_access_limits(&mut self) -> bool {
        let my_id = Config::get_id();
        let from_id = self.lr.my_id.clone();
        let url = "https://$ServerDomain/api/access-check";
        let client = match reqwest::Client::builder()
            .timeout(Duration::from_secs(5))
            .build()
        {
            Ok(c) => c,
            Err(_) => return true,
        };
        let resp = match client
            .get(url)
            .query(&[("peer_id", my_id.as_str()), ("from_peer", from_id.as_str())])
            .send()
            .await
        {
            Ok(r) => r,
            Err(e) => {
                log::warn!("itDesk access-check unreachable: {e}");
                return true;
            }
        };
        let val: Value = match resp.json().await {
            Ok(v) => v,
            Err(_) => return true,
        };
        let allowed = val.get("allowed").and_then(|v| v.as_bool()).unwrap_or(true);
        if !allowed {
            let reason = val
                .get("reason")
                .and_then(|v| v.as_str())
                .unwrap_or("Access denied by server policy");
            self.send_login_error_before_close(reason).await;
            return false;
        }
        let limit_sec = val
            .get("effective_limit_sec")
            .and_then(|v| v.as_u64())
            .unwrap_or(0);
        if limit_sec > 0 {
            ITDESK_SESSION_DEADLINES
                .lock()
                .unwrap()
                .insert(self.inner.id(), Instant::now() + Duration::from_secs(limit_sec));
        } else {
            ITDESK_SESSION_DEADLINES.lock().unwrap().remove(&self.inner.id());
        }
        true
    }

    async fn check_id_whitelist(&mut self) -> bool {
        if !self.check_itdesk_access_limits().await {
            return false;
        }
"@
    $cc = [regex]::new([regex]::Escape($wlAnchor)).Replace($cc, $helperMethod, 1)

    # Проверяем таймер лимита внутри цикла соединения (работает и во время передачи файлов) и чистим при выходе
    $timerAnchor = '                _ = conn.file_timer.tick() => {'
    if ($cc -notmatch [regex]::Escape($timerAnchor)) {
        throw "Не найден якорь conn.file_timer.tick() в $connFile"
    }
    $timerReplacement = @"
                _ = conn.file_timer.tick() => {
                    let itdesk_expired = ITDESK_SESSION_DEADLINES
                        .lock()
                        .unwrap()
                        .get(&id)
                        .map(|d| Instant::now() >= *d)
                        .unwrap_or(false);
                    if itdesk_expired {
                        ITDESK_SESSION_DEADLINES.lock().unwrap().remove(&id);
                        manual_disconnect = true;
                        conn.send_close_reason_no_retry("Время сеанса истекло (лимит itDesk)").await;
                        conn.on_close("itDesk time limit", true).await;
                        break;
                    }
"@
    $cc = [regex]::new([regex]::Escape($timerAnchor)).Replace($cc, $timerReplacement, 1)

    $exitLoopAnchor = '        log::info!("#{} connection loop exited", id);'
    if ($cc -notmatch [regex]::Escape($exitLoopAnchor)) {
        throw "Не найден якорь connection loop exited в $connFile"
    }
    $exitLoopReplacement = @"
        ITDESK_SESSION_DEADLINES.lock().unwrap().remove(&id);
        log::info!("#{} connection loop exited", id);
"@
    $cc = [regex]::new([regex]::Escape($exitLoopAnchor)).Replace($cc, $exitLoopReplacement, 1)

    Set-Content -Path $connFile -Value $cc -Encoding UTF8
    Write-Host "Увеличен SWITCH_SIDES_UUID_TTL до 60 сек и добавлена проверка лимитов itDesk в $connFile"
}
