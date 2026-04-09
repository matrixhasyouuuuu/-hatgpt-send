# Coordinator UX Refactor Plan

## Goal

Поднять `chatgpt-send` до уровня, где координатор роя может зайти в проект и без лишнего контекстного поиска сразу:

- увидеть активные и недавние запуски;
- понять состояние каждого child/pool run;
- быстро снять кусок ответа/лога/статуса;
- наблюдать прогресс в live-режиме;
- не помнить вручную, какой именно скрипт и JSON за что отвечает.

## Main pain points

1. Данные уже есть, но они размазаны между:
   - `spawn_second_agent`
   - `child_status.sh`
   - `child_run_monitor.sh`
   - `child_fleet_monitor.sh`
   - `fleet_follow.sh`
   - `agent_pool_run.sh`
2. Координатору приходится помнить артефакты и пути:
   - `fleet.summary.json`
   - `child_result.json`
   - `*.monitor.status.json`
   - `*.last.txt`
   - `*.status.log`
3. Нет одного UX facade для повседневной работы.

## Chosen approach

Рекомендованный путь: не переписывать существующие примитивы оркестрации, а сделать поверх них coordinator facade.

Почему это лучше, чем полный rewrite:

- уже есть рабочие low-level артефакты и тесты;
- можно быстро улучшить ежедневный UX без риска сломать ядро;
- facade дает единый операторский вход, не уничтожая накопленную инфраструктуру мониторинга.

## Implementation phases

### Phase 1: Single-run observability

Сделать `spawn_second_agent --wait` прозрачным:

- авто-монитор не выключать в wait-режиме;
- печатать `WAIT_PROGRESS`;
- fail early на orphaned child;
- дать нормализованный single-run статус через отдельный helper.

Статус: сделано.

### Phase 2: Coordinator facade

Сделать единый `bin/swarm`:

- `recent` для discovery;
- `show` для нормализованной сводки;
- `peek` для быстрого чтения хвостов/полных артефактов;
- `watch` для live-наблюдения.

Статус: сделано.

### Phase 3: Better progress semantics

Следующие улучшения:

- richer hashes / progress signatures per agent;
- explicit “changed since last snapshot” markers;
- фильтры по active/failed/stuck;
- быстрые shortcuts вида `latest pool`, `latest child`.

Что уже закрыто:

- activity hash/tail fallback теперь берется не только из `last.txt`, но и из `status/log`, если `last.txt` еще пуст;
- алиасы `latest`, `latest-child`, `latest-pool`, `active`, `active-child`, `active-pool`;
- `peek --source auto` теперь выбирает живой артефакт по activity source.
- pool child selection стал безопаснее: `show` печатает `row=N`, `peek --agent #N` выбирает именно этот child, а неоднозначные `agent_id` больше не резолвятся молча.
- `monitor-log` source теперь поддерживается и для pool child-ов, когда соответствующий артефакт существует.
- running child больше не выглядит “как будто уже отчитался”: незаполненные report-поля рендерятся как `pending`, а не как ложный `none`.
- discovery получил state filters (`recent --state ...`) для быстрого triage по `running`, `done_fail`, `orphaned` и т.д.
- добавлены progress-age / stale markers, чтобы различать “процесс жив” и “по факту давно нет движения”.
- `watch` теперь показывает `changed=` и `stale=` в header, то есть дает быстрый сигнал о движении роя без ручного сравнения хвостов.

Что остается следующим шагом:

- compact multi-run summary/report view.
- более сильные filters/shortcuts поверх `recent` (`--failed-only`, `--stuck-only`, presets для coordinator triage).
- richer delta reporting в `watch`/`recent` (не только `changed=N`, но и список конкретно изменившихся child-ов при необходимости).

Статус: частично сделано.

### Phase 4: Stronger operator ergonomics

Следующие улучшения:

- markdown/compact report view прямо из `bin/swarm`;
- “inspect child report fields” режим;
- открытие конкретного артефакта по алиасу (`reply`, `checks`, `result`);
- удобный summary для нескольких recent runs сразу.

Статус: следующий приоритет после Phase 3.

## Success criteria

Рефакторинг успешен, если координатор может:

1. одной командой найти актуальный run;
2. одной командой понять состояние child/pool;
3. одной командой увидеть, что именно агент уже написал;
4. live-наблюдать прогресс без ручного чтения нескольких файлов;
5. не помнить внутренние имена всех monitor/summary/status артефактов.
