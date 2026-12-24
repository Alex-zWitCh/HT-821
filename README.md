# HT-821 — кастомная прошивка PIC12F508 (AUTO)

[Русский](#русский) | [English](#english) | [Releases](https://github.com/Alex-zWitCh/HT-821/releases)

<img src="docs/HT-821.jpg" alt="Фонарь HT-821" width="360">

### Видео / Video

Демонстрация того, что получилось в итоге / Demo of the final result:

[![HT-821 demo video](https://img.youtube.com/vi/mLtgJkXDScM/0.jpg)](https://youtu.be/mLtgJkXDScM)

Ссылка / Link: <https://youtu.be/mLtgJkXDScM>

---

## Русский

### О фонаре

**HT-821** — аккумуляторный USB-налобный фонарь: **12 COB-светодиодов** (рассеянный свет) и **один мощный светодиод с фокусирующим проектором**. Питание — от литиевого аккумулятора, зарядка через micro-USB. Штатные режимы: «3 режима», стробоскоп, маяк, SOS.

### Что было не так в оригинале

- **Не было слабого свечения** — только яркий свет;
- **Не было удобного включения и переключения** — только перебор режимов;
- **На плате не был распаян дополнительный светодиод**, хотя место и цепь под него разведены;
- Присутствовал **бесполезный режим стробоскопа** (а также маяк/SOS), который никому не нужен.

### Что сделано

- Написана своя прошивка для **PIC12F508** — вариант **AUTO**: плавное управление яркостью, фиксированный минимум, автоматические таймауты и сон. Исходник с подробными комментариями: [`src/main.asm`](src/main.asm).
- **GP1 и GP2 поменяны местами**: кнопка 2 переведена с GP2 на GP1, а цепь красного (третьего) светодиода — с GP1 на GP2. У PIC12F508 внутренние подтяжки и пробуждение по изменению пина есть только на GP0/GP1/GP3; после перестановки обе кнопки (GP1 и GP3) имеют внутреннюю подтяжку и могут будить МК из сна.
- **Активирован третий (красный) светодиод**, который был разведён на плате, но не распаян: добавлен светодиод с резистором и подключён к цепи управления. В прошивке это режим красного света.
- Убраны стробоскоп/маяк/SOS. Управление стало прямым: 50 %, 100 %, ~2 %, красный свет.
- Фото доработок — **в конце документа**.

### Прошивка AUTO

Каналы:

- **LED1** — GP5, низкоуровневый ключ (N-канальный MOSFET), программный ШИМ;
- **LED2** — GP0, питание, программный ШИМ;
- **красный / третий светодиод** — GP2 (вкл/выкл).

Кнопки: **кнопка 1 — GP3**, **кнопка 2 — GP1**; активный низкий уровень, внутренние подтяжки, пробуждение по изменению.

Управление для каждого канала:

- **Одиночное нажатие** — переключает канал: выкл → 50 % → выкл. Одиночное действие срабатывает через ~300 мс после отпускания (окно двойного клика).
- **Двойное нажатие** (два коротких в пределах ~300 мс) — **100 %** (постоянный высокий уровень, без ШИМ).
- **Удержание ~800 мс** на включённом канале — фиксированные **~2 %** (3/128 ≈ 2.3 %). Ступенчатой регулировки нет; повторное удержание на ~2 % перезапускает 20-часовой таймер.
- **Удержание ~800 мс** при обоих выключенных каналах — **режим красного света**. В красном режиме удержания игнорируются; любое короткое нажатие любой кнопки выключает красный и переводит в «всё выключено».
- Удержание кнопки выключенного канала при включённом другом игнорируется.

Автоматические таймеры (режим AUTO):

| Состояние канала | Через | Действие |
|---|---|---|
| 100 % | ~1 час | переход на ~2 % |
| 50 % | ~2 часа | переход на ~2 % |
| ~2 % | ~20 часов | выключение и сон |
| красный свет | ~20 часов | выключение и сон |

Смена режима канала сбрасывает его таймер.

**Точность таймеров.** Таймеры квантованы 5-минутными единицами и привязаны к общему времени, поэтому срабатывание возможно на несколько минут раньше номинала (примерно 55–60 мин, 115–120 мин, 19 ч 55 мин – 20 ч). Точность часов зависит от внутреннего RC-генератора PIC12F508 (заводская точность ~±1 % и температурный дрейф).

**Сон и пробуждение:**

- в полностью выключенном состоянии (оба канала 0, красный выключен, нет ожидающего клика, кнопки отпущены) МК уходит в `SLEEP`;
- нажатие кнопки на GP1 или GP3 будит МК (wake-on-change reset), прошивка перезапускается и обрабатывает нажатие;
- ШИМ: 128 шагов, ~514 Гц; 100 % — непрерывный высокий уровень; ~2 % — 3/128; дребезг ~15.6 мс.

### Распиновка после доработки

| PIC12F508 | Направление | Назначение |
|---|---|---|
| GP0 (pin 7) | выход | питание LED2, программный ШИМ |
| GP1 (pin 6) | вход | кнопка 2 (активный низкий, подтяжка, пробуждение) |
| GP2 (pin 5) | выход | красный / третий светодиод (транзистор) |
| GP3 (pin 4) | вход | кнопка 1 (активный низкий, подтяжка, пробуждение; только вход) |
| GP4 (pin 3) | выход | не используется, низкий |
| GP5 (pin 2) | выход | низкоуровневый ключ LED1, программный ШИМ |

В исходной плате GP1 — красный диод, GP2 — кнопка 2; доработка меняет их местами.

### Сборка

Исходник: [`src/main.asm`](src/main.asm) (подробные комментарии в коде). Сборка варианта AUTO:

```sh
gpasm -p12f508 \
  -DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1 -DOPT_TIMEOUT=1 \
  -o build/firmware-auto.hex src/main.asm
```

или:

```sh
make auto
```

Конфигурация: `_IntRC_OSC & _WDT_OFF & _MCLRE_OFF & _CP_OFF` (`0x0FEA`), заводское слово калибровки `0x1FF` не записывается.

В `src/main.asm` также содержатся другие экспериментальные варианты сборки (BASE / SLEEP / LOWBAT) и заметки [`docs/power_sense.md`](docs/power_sense.md); в релиз входит именно **AUTO**.

### Релиз v1.0

Готовый бинарник прикреплён к релизу:
**[HT-821 v1.0](https://github.com/Alex-zWitCh/HT-821/releases/tag/v1.0)**

Логика и тайминги проверены в gpsim (69 проверок: клики, удержания, красный режим, таймеры, сон, ШИМ, уровни выходных пинов). Симуляция не доказывает электрические параметры и точность внутреннего RC.

### Подключение программатора (PICkit 3 / 3.5) и питание

PIC12F508, 8-выводный корпус, **pin 1 — точка/выемка**. Разъём PICkit 3/3.5 (6 контактов; ориентируйтесь на подписи на программаторе):

| PICkit 3/3.5 | Сигнал | PIC12F508 |
|---|---|---|
| 1 | VPP / MCLR | **pin 4** (GP3) |
| 2 | VDD | **pin 1** |
| 3 | VSS / GND | **pin 8** |
| 4 | PGD / ICSPDAT | **pin 7** (GP0) |
| 5 | PGC / ICSPCLK | **pin 6** (GP1) |
| 6 | PGM / LVP | **не подключать** |

- **Программатор не потянет мощные светодиоды.** Если при прошивке мощные LED/транзисторы остаются в цепи и питаются от программатора, будет просадка питания, PICkit отвалится или не прочитает ID (`0x000`). Варианты:
  1. **Отключить/разорвать мощные цепи** (управляющие резисторы/затворы транзисторов, питание светодиодов) на время прошивки — тогда PICkit может питать PIC (3.3 В).
  2. **Питать плату от внешнего источника** (Li-элемент или лабораторный БП 3.3 В), а PICkit использовать только как ICSP-интерфейс; **не включать питание цели от программатора** (в MPLAB IPE — external power, в `ipecmd` — без `-W`). Провод VDD PICkit (pin 2) при этом всё равно подключается к pin 1 для контроля напряжения.
- Не подавать питание от PICkit одновременно с подключённым Li-элементом.
- Не нажимать кнопки на **GP3** (VPP) и **GP1** (PGC) во время прошивки. На GP0 (PGD) висит управление LED2 — при прошивке его лучше отключить; на GP0/GP1 не должно быть лишних конденсаторов/нагрузок.
- Подключение: GND — первым, затем VDD/VPP/PGD/PGC; провода короткие; после прошивки отключить программатор.
- Для PICkit 3 нужна **MPLAB X IPE не новее v6.20** (в v6.25+ поддержка PICkit 3 удалена). Клону PICkit 3.5 может потребоваться штатная прошивка `Baseline 01.56.09` (в нашем опыте обновляется автоматически при первом подключении).
- Высокий ток мощных светодиодов может просаживать Li-элемент и «поднимать» землю; для стабильной работы желательны раздельные/звездой земли силовой части и МК, развязка по питанию МК (100 нФ + 10 мкФ) и, при необходимости, отдельный стабилизатор для МК.

---

## English

### About the flashlight

**HT-821** is a rechargeable USB headlamp with **12 COB LEDs** (flood light) and **one high-power LED with a focusing lens**. It is powered by a lithium battery and charged via micro-USB. Stock modes: "3 modes", strobe, beacon, SOS.

### What was wrong with the stock version

- **No low-brightness mode** — only full-bright light;
- **No convenient on/off and mode switching** — only cycling through modes;
- **The extra LED was not populated** on the board, although its footprint and driver were routed;
- It had a **useless strobe mode** (plus beacon/SOS) that nobody needs.

### What was changed

- A custom **PIC12F508** firmware was written — the **AUTO** variant: brightness control, a fixed low level, automatic timeouts and sleep. Source with detailed comments: [`src/main.asm`](src/main.asm).
- **GP1 and GP2 are swapped**: button 2 moved from GP2 to GP1, and the red (third) LED driver moved from GP1 to GP2. On the PIC12F508, internal weak pull-ups and wake-on-change are available only on GP0/GP1/GP3; after the swap both buttons (GP1 and GP3) have pull-ups and can wake the MCU from sleep.
- **The third (red) LED was populated and enabled**: it was routed on the PCB but not soldered; a red LED with a resistor was added and connected to its driver. The firmware uses it as the red-light mode.
- Strobe/beacon/SOS are removed. Control is direct: 50 %, 100 %, ~2 %, red light.
- Modification photos are at the **end of this document**.

### AUTO firmware

Channels:

- **LED1** — GP5, low-side N-channel MOSFET switch, software PWM;
- **LED2** — GP0, power switch, software PWM;
- **red / third LED** — GP2 (on/off).

Buttons: **button 1 — GP3**, **button 2 — GP1**; active low, internal pull-ups, wake-on-change.

Controls (per channel):

- **Single click** — toggles the channel: off → 50 % → off. A single-click action is applied after the ~300 ms double-click window expires.
- **Double click** (two short clicks within ~300 ms) — **100 %** (constant high, no PWM).
- **Hold ~800 ms** on an ON channel — fixed **~2 %** (3/128 ≈ 2.3 %). There is no stepping; holding again at ~2 % restarts the 20-hour timer.
- **Hold ~800 ms** with both channels off — **red-light mode**. Holds are ignored while red is on; any short click of either button turns red off and returns to all-off.
- Holding the button of an OFF channel while the other channel is ON is ignored.

Automatic timeouts (AUTO):

| Channel state | After | Action |
|---|---|---|
| 100 % | ~1 hour | drop to ~2 % |
| 50 % | ~2 hours | drop to ~2 % |
| ~2 % | ~20 hours | turn off and sleep |
| red light | ~20 hours | turn off and sleep |

Changing a channel's mode restarts that channel's timer.

**Timer accuracy.** The timers use 5-minute units aligned to a shared timebase, so they may fire a few minutes earlier than nominal (about 55–60 min, 115–120 min, 19 h 55 min – 20 h). Clock accuracy depends on the PIC12F508 internal RC oscillator (factory ~±1 % plus temperature drift).

**Sleep and wake:**

- in the all-off state (both channels 0, red off, no pending click, buttons released) the MCU executes `SLEEP`;
- a button press on GP1 or GP3 wakes the MCU via a wake-on-change reset; the firmware restarts and processes the press;
- PWM: 128 steps, ~514 Hz; 100 % is a continuous high level; ~2 % is 3/128; debounce is ~15.6 ms.

### Pinout after modification

| PIC12F508 | Direction | Function |
|---|---|---|
| GP0 (pin 7) | out | LED2 power, software PWM |
| GP1 (pin 6) | in | button 2 (active low, pull-up, wake) |
| GP2 (pin 5) | out | red / third LED (transistor) |
| GP3 (pin 4) | in | button 1 (active low, pull-up, wake; input-only) |
| GP4 (pin 3) | out | unused, low |
| GP5 (pin 2) | out | LED1 low-side switch, software PWM |

On the stock board GP1 is the red LED and GP2 is button 2; the modification swaps them.

### Build

Source: [`src/main.asm`](src/main.asm) (detailed comments in the code). Build the AUTO variant:

```sh
gpasm -p12f508 \
  -DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1 -DOPT_TIMEOUT=1 \
  -o build/firmware-auto.hex src/main.asm
```

or:

```sh
make auto
```

Configuration: `_IntRC_OSC & _WDT_OFF & _MCLRE_OFF & _CP_OFF` (`0x0FEA`); the factory calibration word at `0x1FF` is not written.

`src/main.asm` also contains other experimental build variants (BASE / SLEEP / LOWBAT) and notes in [`docs/power_sense.md`](docs/power_sense.md); the release is **AUTO**.

### Release v1.0

The ready-to-flash binary is attached to the release:
**[HT-821 v1.0](https://github.com/Alex-zWitCh/HT-821/releases/tag/v1.0)**

The logic and timing were verified in gpsim (69 checks: clicks, holds, red mode, timers, sleep, PWM, actual output pin levels). Simulation does not prove electrical performance or internal RC accuracy.

### Programmer connection (PICkit 3 / 3.5) and target power

PIC12F508, 8-pin package, **pin 1 = dot/notch**. PICkit 3/3.5 6-pin header (follow the labels on your programmer):

| PICkit 3/3.5 | Signal | PIC12F508 |
|---|---|---|
| 1 | VPP / MCLR | **pin 4** (GP3) |
| 2 | VDD | **pin 1** |
| 3 | VSS / GND | **pin 8** |
| 4 | PGD / ICSPDAT | **pin 7** (GP0) |
| 5 | PGC / ICSPCLK | **pin 6** (GP1) |
| 6 | PGM / LVP | **not connected** |

- **The programmer cannot power the high-power LEDs.** If the high-current LED circuits/transistors stay connected and are powered by the programmer, the supply will sag, the PICkit will disconnect or fail to read the ID (`0x000`). Two options:
  1. **Disconnect/isolate the high-current LED circuits** during programming (lift the transistor control resistors/gates, disconnect LED power) — then the PICkit can power the PIC at 3.3 V.
  2. **Power the board from an external source** (Li cell or a 3.3 V bench supply) and use the PICkit only as the ICSP interface; **do not enable target power from the programmer** (external power in MPLAB IPE, no `-W` in `ipecmd`). The PICkit VDD wire (pin 2) must still be connected to pin 1 for voltage sensing.
- Do not apply programmer target power while the Li cell is connected.
- Do not press the buttons on **GP3** (VPP) or **GP1** (PGC) during programming. GP0 (PGD) drives LED2 — disconnect that load during programming; no extra capacitors/loads on GP0/GP1.
- Connect GND first, then VDD/VPP/PGD/PGC; keep wires short; disconnect the programmer after flashing.
- A PICkit 3 requires **MPLAB X IPE v6.20 or older** (PICkit 3 support was removed in v6.25+). A PICkit 3.5 clone may need the standard `Baseline 01.56.09` firmware (in our experience it was updated automatically on first connect).
- High LED current can sag the Li cell and lift ground; for reliable operation use separate/star grounds for the power stage and the MCU, decouple the MCU supply (100 nF + 10 µF), and consider a separate regulator for the MCU.

---

## Доработки: фото / Hardware modifications: photos

Доработки: **перестановка GP1/GP2** (кнопка 2 → GP1, красный/третий диод → GP2) и **активация третьего (красного) светодиода**, который был разведён на плате, но не распаян. На фото также видны подпайки/провода и подключение к программатору.

Modifications: **GP1/GP2 swap** (button 2 → GP1, red/third LED → GP2) and **enabling the third (red) LED**, which was routed on the PCB but not populated. The photos also show the added wiring and the programmer connection.

<table>
<tr>
<td width="50%">
<img src="docs/20261224_165123.jpg" alt="Доработка платы, фото 1" width="320"><br>
<b>Фото 1.</b> Плата после доработки: добавленный красный (третий) светодиод с резистором, переделанные цепи, подпайки/провода и подключение к программатору.<br>
<b>Photo 1.</b> Modified board: added red (third) LED with resistor, reworked wiring and the programmer connection.
</td>
<td width="50%">
<img src="docs/20261224_185755.jpg" alt="Доработка платы, фото 2" width="320"><br>
<b>Фото 2.</b> Плата после доработки: перестановка цепей GP1/GP2, подпайка третьего диода и проводов.<br>
<b>Photo 2.</b> Modified board: GP1/GP2 rework, third LED and wiring.
</td>
</tr>
</table>
