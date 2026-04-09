# Deep Project Analysis: chatgpt-send

Дата анализа: 2026-03-05  
Проект: `/home/matrix/projects/chatgpt-send`

## 1) Объем анализа и методика

Запрос: "изучить проект для последующих доработок". Анализ выполнен по направлениям:
- `db-analyzer`
- `tools-inspector`
- `logs-hunter`
- `crm-explorer`
- `webhook-analyzer`

Фактические источники:
- код в `bin/` и `scripts/`
- эксплуатационные документы в `README.md`, `docs/*.md`
- контракты JSON и runtime-gates

Ключевые поисковые команды (выполнены по рабочему дереву проекта):
- `rg -n "sqlite|postgres|mysql|mongo|redis|sqlalchemy|psycopg|pg8000|aiosqlite" bin scripts README.md docs`
- `rg -n "CREATE TABLE|ALTER TABLE|migration|migrate" bin scripts README.md docs`
- `rg -n -e "\bbitrix\b" -e "\bamocrm\b" -e "\boauth\b" -e "\brefresh_token\b" -e "\bclient_secret\b" bin scripts README.md docs`
- `rg -n -e "\bfastapi\b" -e "\bflask\b" -e "\bdjango\b" -e "\bexpress\b" -e "\bwebhook\b" -e "\bcallback\b" -e "\breceiver\b" bin scripts README.md docs`

Результат поиска:
- по strict DB/SQL паттернам в коде совпадений не найдено;
- по webhook/server framework паттернам в коде совпадений не найдено;
- по CRM паттернам в коде нет интеграций; найден только sanitizer-паттерн для `token/secret`.

## 2) Карта проекта и текущая архитектура

### 2.1 Точка входа и модульная сборка
- Главный CLI: `bin/chatgpt_send` (`bin/chatgpt_send:1`).
- Корень состояния (`ROOT`) строится через symlink-safe resolution (`bin/chatgpt_send:14-22`).
- Инфраструктурное состояние в `state/` (chat/work URL, sessions, ack, protocol, checkpoint) (`bin/chatgpt_send:38-44`).
- Загрузка модулей `core.sh`, `runtime.sh`, `commands.sh`, `send_pipeline.sh`, `main_flow.sh` (`bin/chatgpt_send:139-163`).

### 2.2 Назначение проекта
- Проект позиционируется как локальный CLI-bridge между терминалом и ChatGPT Web без API-ключей (`README.md:3-5`).
- Рабочая модель: Codex (исполнение) + Specialist (длинный контекст в веб-чате) (`README.md:7-11`).
- Это UI automation и она хрупка к изменениям веб-интерфейса (`README.md:13`).

### 2.3 Хранилище и чувствительные данные
- Дедицированный browser profile: `state/manual-login-profile` (`bin/chatgpt_send:33`, `README.md:132`).
- Состояние и cookies считаются чувствительными (`README.md:372-379`).
- `state/` и `*.log` исключены из git (`.gitignore:1-2`, `.gitignore:9`).

## 3) db-analyzer (БД, хранение, история)

### 3.1 Что найдено
- Используется файловое состояние (JSON/JSONL/MD), не СУБД.
- Основные файлы состояния:
  - `state/chatgpt_url.txt` (`bin/chatgpt_send:38`)
  - `state/work_chat_url.txt` (`bin/chatgpt_send:39`)
  - `state/chats.json` (`bin/chatgpt_send:40`)
  - `state/sessions.md` (`bin/chatgpt_send:41`)
  - `state/ack.json` (`bin/chatgpt_send:42`)
  - `state/protocol.jsonl` (`bin/chatgpt_send:43`)
  - `state/last_specialist_checkpoint.json` (`bin/chatgpt_send:44`)
- `ops_snapshot` строит runtime-state из файлов `state/*` + CDP (`bin/ops_snapshot:47-57`, `bin/ops_snapshot:71-99`, `bin/ops_snapshot:168-204`).
- Run-level persistence и evidence:
  - run dir: `state/runs/$RUN_ID` (`bin/lib/chatgpt_send/runtime.sh:610-615`)
  - manifest: `manifest.json` (`bin/lib/chatgpt_send/runtime.sh:662-687`)
  - summary: `summary.json` (`bin/lib/chatgpt_send/runtime.sh:689-719`)
  - evidence snapshot bundle (`bin/lib/chatgpt_send/runtime.sh:754-960`).
- Planner preflight token:
  - write: `state/status/preflight_token.v1.json` (`bin/lib/chatgpt_send/commands.sh:1690-1744`)
  - read/freshness gating (`bin/lib/chatgpt_send/commands.sh:1041-1119`).

### 3.2 Что не найдено
- Подключения к `sqlite/postgres/mysql/mongo/redis` в коде не обнаружены.
- SQL DDL (`CREATE TABLE`, `ALTER TABLE`) и миграционные скрипты не обнаружены.
- ORM и DB migration framework в проекте не используется.

### 3.3 Вывод по data-flow
- Источник: активный ChatGPT tab через CDP + локальные state-файлы.
- Цель: idempotent-safe pipeline с checkpoint/protocol/ack состоянием.
- Проект сегодня file-state oriented; слоя "внешней БД" нет.

## 4) tools-inspector (инструменты, агенты, ошибки)

### 4.1 Основные компоненты
- Core CLI/оркестрация: `bin/chatgpt_send` + lib-модули (`bin/chatgpt_send:139-163`).
- CDP automation runtime: `bin/cdp_chatgpt.py` (`bin/cdp_chatgpt.py:1-12`).
- Send pipeline с hard-guards: `bin/lib/chatgpt_send/send_pipeline.sh` (`bin/lib/chatgpt_send/send_pipeline.sh:2-3`, `bin/lib/chatgpt_send/send_pipeline.sh:243-275`).
- UX facade/операторские команды (`status`, `explain`, `step`, `doctor`): `bin/lib/chatgpt_send/commands.sh` (`bin/lib/chatgpt_send/commands.sh:4-15`, `bin/lib/chatgpt_send/commands.sh:484-486`, `bin/lib/chatgpt_send/commands.sh:2073-2235`).
- Child/swarm orchestration: `bin/spawn_second_agent` (`bin/spawn_second_agent:17-70`).
- Pool/fleet orchestration: `scripts/agent_pool_run.sh` (`scripts/agent_pool_run.sh:1-7`, `scripts/agent_pool_run.sh:77-106`).
- Fleet monitor: `scripts/child_fleet_monitor.sh` (`scripts/child_fleet_monitor.sh:4-29`).

### 4.2 Защиты, retries, recovery
- Global lock для CLI-run (`flock`, timeout, `E_LOCK_TIMEOUT`) (`bin/chatgpt_send:166-190`).
- Chat single-flight lock (`E_CHAT_SINGLE_FLIGHT_TIMEOUT`) (`bin/lib/chatgpt_send/core.sh:663-701`).
- CDP recover single-flight + cooldown (`bin/lib/chatgpt_send/core.sh:226-275`).
- Timeout budget control и реакция `E_TIMEOUT_BUDGET_EXCEEDED` (`bin/lib/chatgpt_send/core.sh:540-576`).
- Dispatch retry/recover в send pipeline (`bin/lib/chatgpt_send/send_pipeline.sh:740-785`).
- Timeout status4 -> confirm-only/no-resend (`bin/lib/chatgpt_send/send_pipeline.sh:788-1001`).
- Final dedupe/no-blind-resend перед send (`bin/lib/chatgpt_send/send_pipeline.sh:616-693`).
- Postsend verify route-safe (`bin/lib/chatgpt_send/send_pipeline.sh:1016-1038`).

### 4.3 Контроль route и UI-контракт
- Route guard до критичных действий (`bin/cdp_chatgpt.py:1068-1098`).
- Fetch-last включает UI diagnostics/fingerprint/checkpoint (`bin/cdp_chatgpt.py:1100-1250`).
- UI contract probe с `E_UI_CONTRACT_FAIL` (`bin/cdp_chatgpt.py:1348-1381`).
- `fetch_last_via_cdp` fail-closed на route mismatch/UI not ready (`bin/lib/chatgpt_send/runtime.sh:139-167`).

### 4.4 Planner/операторский фасад
- `status.v1` формируется из ops/checkpoint/latest run/swarm snapshot (`bin/lib/chatgpt_send/commands.sh:337-350`).
- `explain.v1` маппит runtime errors и evidence (`bin/lib/chatgpt_send/commands.sh:484-546`, `bin/lib/chatgpt_send/commands.sh:564-630`).
- `step.v1` строит gates/decision/operator_summary и в MVP делегирует send в safe pipeline (`bin/lib/chatgpt_send/commands.sh:955-960`, `bin/lib/chatgpt_send/commands.sh:1551-1621`, `bin/lib/chatgpt_send/commands.sh:1927-1994`).
- Контракты документированы в `docs/JSON_CONTRACTS.md` (`docs/JSON_CONTRACTS.md:1-3`, `docs/JSON_CONTRACTS.md:5-22`, `docs/JSON_CONTRACTS.md:76-99`).

### 4.5 Swarm/pool инструменты
- `spawn_second_agent` проверяет полный swarm context, не допускает partial swarm (`bin/spawn_second_agent:273-307`).
- Child prompt contract требует русскоязычный отчет + `CHILD_*` поля (`bin/spawn_second_agent:460-519`).
- Browser/read-only policy enforcement в child runner (`bin/spawn_second_agent:1002-1119`).
- Pool имеет single-flight lock `E_POOL_ALREADY_RUNNING` (`scripts/agent_pool_run.sh:661-673`).

## 5) logs-hunter (логи, трассировки, история)

### 5.1 Что логируется
- Основной protocol ledger: `state/protocol.jsonl` (`bin/chatgpt_send:43`).
- Chrome runtime log: `/tmp/chatgpt_send_chrome_<port>.log` или `${LOG_DIR}/cdp/chrome_<port>.log` (`bin/lib/chatgpt_send/core.sh:1966-1973`).
- Timeout budget history: `state/timeout_budget_events.log` (`bin/lib/chatgpt_send/core.sh:536-538`).
- Run artifacts: `manifest.json`, `summary.json`, evidence dir (`bin/lib/chatgpt_send/runtime.sh:662-719`, `bin/lib/chatgpt_send/runtime.sh:754-960`).
- Evidence включает `tabs.json`, `version.json`, `contract.json`, `probe_last.json`, `fetch_last.json/.log`, `process.json`, `doctor.jsonl`, `ops_snapshot.json`, `ps.txt`, `net.txt`, `env.json` (`bin/lib/chatgpt_send/runtime.sh:773-953`).
- Pool/fleet логи и сводки:
  - `fleet.monitor.log`, `fleet.summary.json/csv`, `pool.watchdog.log` (`scripts/agent_pool_run.sh:363-365`, `scripts/agent_pool_run.sh:382-383`)
  - monitor snapshots, heartbeat/events (`scripts/child_fleet_monitor.sh:113-115`, `scripts/child_fleet_monitor.sh:939-1253`).

### 5.2 Санитизация и утечки
- Секреты редактируются regex-санитайзером (`token/access_token/password/secret/...`) (`bin/lib/chatgpt_send/core.sh:1196-1223`).
- Sanitizer применяется к evidence-файлам после capture (`bin/lib/chatgpt_send/runtime.sh:942-953`).
- Локальное `state/` и `*.log` исключены из git (`.gitignore:1-2`, `.gitignore:9`).

### 5.3 Ротация/retention
- Явной ротации для core логов нет (single files + run-dir artifacts).
- Для pool есть GC/retention механизм через `scripts/fleet_gc.sh` и параметры `POOL_GC_*` (`scripts/agent_pool_run.sh:48-53`, `scripts/agent_pool_run.sh:569-615`).

## 6) crm-explorer (CRM интеграции)

### 6.1 Что найдено
- CRM-интеграции (`bitrix`, `amocrm`, `lead/deal sync`, pipeline API) в коде не найдены.
- Единственное совпадение по OAuth/token терминам в коде: sanitizer regex, не интеграция (`bin/lib/chatgpt_send/core.sh:1213-1214`).

### 6.2 Что не найдено
- CRM endpoint clients.
- OAuth flow для внешних CRM.
- Sync layer ChatGPT <-> CRM.

Итог: **по направлению CRM — не найдено**.

## 7) webhook-analyzer (API, вебхуки, endpoints)

### 7.1 Что найдено
- Проект не поднимает публичный HTTP server.
- Есть локальный HTTP-клиент к Chrome CDP на `127.0.0.1:<port>`:
  - `/json/version` (`bin/lib/chatgpt_send/core.sh:204`, `bin/lib/chatgpt_send/runtime.sh:776`)
  - `/json/list` (`bin/lib/chatgpt_send/core.sh:1804`, `bin/cdp_chatgpt.py:1479`)
  - `/json/new` (`bin/lib/chatgpt_send/core.sh:1764-1775`)
  - `/json/close` (`bin/lib/chatgpt_send/core.sh:1898`, `bin/lib/chatgpt_send/core.sh:1923`)
  - `/json/activate` (`bin/lib/chatgpt_send/core.sh:2269`).
- `urllib`/WebSocket используется как CDP transport (`bin/cdp_chatgpt.py:9`, `bin/cdp_chatgpt.py:47-50`, `bin/cdp_chatgpt.py:109-127`).

### 7.2 Что не найдено
- `fastapi`, `flask`, `django`, `express` route handlers.
- webhook receiver/callback signature checks.
- внешние входящие API endpoints.

Итог: **по направлению webhook/server endpoints — не найдено** (кроме локального CDP-клиента).

## 8) Дополнительные операционные наблюдения

- CDP bind на localhost (`--remote-debugging-address=127.0.0.1`) (`bin/lib/chatgpt_send/core.sh:1978-1979`).
- Проект удерживает строгую send-безопасность: route guard + dedupe + no-blind-resend + ack gating (`bin/lib/chatgpt_send/send_pipeline.sh:243-275`, `bin/lib/chatgpt_send/send_pipeline.sh:297-308`, `bin/lib/chatgpt_send/send_pipeline.sh:616-693`).
- Multi-agent стек зрелый: есть monitor, heartbeat, events, gate, watchdog, early-abort/retry (`scripts/agent_pool_run.sh:1086-1133`, `scripts/agent_pool_run.sh:1818-1905`, `scripts/child_fleet_monitor.sh:1266-1321`).
- Тестовый контур большой (117 файлов в `test/`), release-gate перечисляет широкую матрицу smoke/chaos/e2e прогонов (`docs/RELEASE_GATE.md:16-85`).

## 9) Риски и приоритетные точки доработки

### P0 (высокий приоритет)
1. Снижение сложности критического send-пути.
   - Сейчас ключевая логика дублирует ветки confirm/reuse/no-resend в очень длинном shell pipeline (`bin/lib/chatgpt_send/send_pipeline.sh:740-1001`).
   - Риск: регрессии при точечных изменениях recovery-веток.

2. Стандартизация кодов ошибок между bash/python слоями.
   - Коды приходят из разных уровней (`cdp_chatgpt.py` exit codes + shell normalization/`RUN_OUTCOME`) (`bin/cdp_chatgpt.py:1766-1772`, `bin/lib/chatgpt_send/send_pipeline.sh:1004-1014`, `bin/lib/chatgpt_send/commands.sh:661-683`).
   - Риск: неоднозначная диагностика в интеграциях.

3. Усиление контрактов around state schema evolution.
   - Много state-файлов и schema-version точек (`status.v1`, `explain.v1`, `step.v1`, `preflight_token.v1`) (`bin/lib/chatgpt_send/commands.sh:338`, `bin/lib/chatgpt_send/commands.sh:715`, `bin/lib/chatgpt_send/commands.sh:1525`, `bin/lib/chatgpt_send/commands.sh:1736`).
   - Нужен единый migration/compatibility policy для длительного сопровождения.

### P1 (средний приоритет)
4. Выделить часть shell-логики в Python-модули для testability.
   - Критичная логика dedupe/confirm/retry сейчас в bash (`bin/lib/chatgpt_send/send_pipeline.sh:616-1001`).

5. Консолидация lock policy.
   - Есть глобальный lock, chat lock, pool lock, monitor lock (`bin/chatgpt_send:166-190`, `bin/lib/chatgpt_send/core.sh:663-708`, `scripts/agent_pool_run.sh:661-673`, `scripts/child_fleet_monitor.sh:217-223`).
   - Нужен единый документ/матрица deadlock-timeout policy.

6. Формализация retention для run artifacts вне pool режима.
   - GC реализован для pool runs (`scripts/agent_pool_run.sh:569-615`), но для одиночных `state/runs/<run_id>` может накапливаться большой объем evidence.

### P2 (под задачу расширения продукта)
7. Если планируется интеграция с внешними системами, потребуется отдельный API/webhook слой.
   - Сейчас серверной API-плоскости нет (см. раздел `webhook-analyzer`).

8. Если планируется CRM-sync, нужен отдельный integration package.
   - Сейчас CRM слой отсутствует (см. раздел `crm-explorer`).

## 10) Короткий итог

`chatgpt-send` в текущем состоянии — это локальный stateful CLI orchestration tool для безопасной работы с ChatGPT Web через CDP, с сильным фокусом на защиту от дублей/ошибочного чата и на наблюдаемость run-level evidence.

По обязательным направлениям:
- `db-analyzer`: внешняя БД/миграции не используются, хранение файловое.
- `tools-inspector`: ядро зрелое, но высока сложность критических shell-веток.
- `logs-hunter`: логирование и evidence развитые, с санитизацией.
- `crm-explorer`: не найдено.
- `webhook-analyzer`: серверных endpoint/webhook receiver не найдено (есть только локальный CDP client).

## 11) Оценка удобства проекта для Codex-агента (текущий запрос)

Запрос: "изучи наш проект, насколько он удобный для тебя и твоих действий".

### 11.1 Как оценивалось
- Роевой запуск по 3 срезам через `spawn_second_agent` в read-only:
  - `arch-ux` (`/tmp/chatgpt-send-swarm-tasks/launch_arch.out`)
  - `friction-risk` (`/tmp/chatgpt-send-swarm-tasks/launch_friction.out`)
  - `runtime-ops` + retry `runtime-ops-2` (`/tmp/chatgpt-send-swarm-tasks/launch_runtime.out`, `/tmp/chatgpt-send-swarm-tasks/launch_runtime_retry.out`)
- Валидные child-отчеты получены для `arch-ux` и `friction-risk`:
  - `/tmp/chatgpt-send-child/child-20260305-173847-3232942/child-20260305-173847-3232942.last.txt`
  - `/tmp/chatgpt-send-child/child-20260305-173848-3233351/child-20260305-173848-3233351.last.txt`
- По runtime-срезу выполнена дополнительная ручная проверка кода (`bin/lib/chatgpt_send/commands.sh`, `bin/spawn_second_agent`, `docs/*`).

### 11.2 Что удобно для Codex (сильные стороны)
1. Явный `JSON-first` интерфейс для автоматизации (`status/explain/step`) и documented machine-loop (`README.md:89-107`, `docs/AI_AGENT_INTEGRATION.md:49-107`, `docs/JSON_CONTRACTS.md:1`).
2. Сильные safety-гейты (ack, route, preflight freshness, no-blind-resend), снижают риск дублирования/неверной вкладки (`AGENTS.md:145-150`, `docs/ERRORS.md:15-37`, `bin/lib/chatgpt_send/send_pipeline.sh:243-275`).
3. Развитая наблюдаемость роевого режима: `RUN_ID`, `LOG/LAST/EXIT`, monitor status JSON, fleet summary (`README.md:278-299`, `bin/spawn_second_agent:1342-1374`).
4. Child orchestration поддерживает явный swarm context (`--agent-id/--agent-name/--team-goal/--peer`), что удобно для координации нескольких исполнителей (`docs/AI_AGENT_INTEGRATION.md:111-139`, `bin/spawn_second_agent:273-307`).

### 11.3 Что мешает (точки трения)
1. Высокая когнитивная сложность конфигурации: большой набор флагов и env-переменных (например, в `ENV_FLAGS` перечислено много ключей) (`docs/ENV_FLAGS.md:5-170`).
2. Короткий preflight TTL по умолчанию (`8s`) часто ведет к `E_PREFLIGHT_STALE` при реальных агентных циклах (`bin/lib/chatgpt_send/commands.sh:1043`, `docs/ENV_FLAGS.md:68`).
3. Непоследовательность примеров `step send` (`--json` есть не везде) повышает риск интеграционных ошибок парсинга (`AGENTS.md:52`, `AGENTS.md:179`, `README.md:97`, `docs/AI_AGENT_INTEGRATION.md:37`).
4. `step auto` по дизайну не выполняет delegated send и возвращает `need_send/exit 74`, то есть orchestration-логика у интегратора усложняется (`bin/lib/chatgpt_send/commands.sh:1891-1901`, `docs/AI_AGENT_INTEGRATION.md:152-160`).
5. Runtime-наблюдение в текущем прогоне показало 2 случая `exit=0` без полноценного child-отчета (только `FLOW_OK phase=read`, без `CHILD_RESULT/CHILD_*` в `LAST_FILE`), что для координатора выглядит как “ложно-успешное завершение” и требует дополнительной валидации полей отчета:
   - `/tmp/chatgpt-send-child/child-20260305-173848-3233185/child_result.json`
   - `/tmp/chatgpt-send-child/child-20260305-174453-3253567/child_result.json`
   - соответствующие `status.log` содержат только `phase=read`.

### 11.4 Итоговая оценка
- Практическая оценка удобства для моей работы как Codex-агента: **7.2/10**.
- Почему не выше:
  - отличная база по safety/JSON/наблюдаемости,
  - но высокая операционная сложность и несколько UX/runtime нюансов мешают "быстрому и стабильному" агентному циклу без ручной подстройки.

### 11.5 Что улучшить первым (приоритет)
1. Ввести строгий gate “child success only with complete report fields” (`CHILD_RESULT` + `CHILD_FILES_TOUCHED` + `CHILD_OVERLAP` + `CHILD_CHECKS`), а не только `exit=0`.
2. Унифицировать документацию machine-flow: везде одинаковый канон для `step send` (предпочтительно с явным `--json` для интеграторов).
3. Поднять/адаптировать preflight TTL по умолчанию или сделать profile-aware/auto-refresh перед `DELEGATE_SEND_PIPELINE`.
