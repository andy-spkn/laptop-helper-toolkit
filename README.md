# Laptop Helper Toolkit

Утилита в трее Windows для **ноутбуков ASUS с установленным [G-Helper](https://github.com/seerge/g-helper)**: несколько полезных скриптов PowerShell в одном меню значка у часов. Проверена на ASUS TUF Gaming A17 (FA706QM).

[![Release](https://img.shields.io/github/v/release/andy-spkn/laptop-helper-toolkit)](https://github.com/andy-spkn/laptop-helper-toolkit/releases/latest)
[![License: MIT](https://img.shields.io/github/license/andy-spkn/laptop-helper-toolkit)](LICENSE)
![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-5391FE?logo=powershell&logoColor=white)
![Windows 11](https://img.shields.io/badge/Windows-11-0078D4)

![Laptop Helper Toolkit](docs/banner.png)

*A Windows tray utility (PowerShell 5.1 + WinForms) for ASUS laptops with G-Helper installed (tested on the TUF Gaming A17): G-Helper power modes and screen brightness switched automatically by power source and Windows Energy Saver, Bluetooth turned off while the laptop sleeps (so it sleeps deeply) and brought back when the adapter drops out, junk cleanup, one log with important Windows events, and automatic removal of the Copilot app that Windows 11 Home keeps reinstalling. The UI is in Russian.*

> **Неофициальный проект.** Не связан с ASUSTeK Computer Inc. и не одобрен ею. ASUS, TUF и TUF Gaming — товарные знаки их владельцев; здесь они упоминаются только чтобы указать, на каком ноутбуке утилита проверена. G-Helper — отдельный независимый проект, утилита лишь нажимает его горячие клавиши.

## Что умеет

| Модуль | Что делает |
|---|---|
| **G-Helper Auto Mode** | Сам переключает режим [G-Helper](https://github.com/seerge/g-helper) и яркость экрана, когда меняется питание или включается энергосбережение Windows. Для каждого случая — свои значения, по умолчанию: зарядка — Turbo 100%, с энергосбережением — Balanced 75%; батарея — Balanced 75%, с энергосбережением — Silent 50%. Работает по уведомлениям Windows, без опроса. |
| **Bluetooth Helper** | Встроенный Bluetooth не даёт ноутбуку глубоко уснуть, пока к нему подключены телефон или наушники. Модуль выключает Bluetooth, когда гаснет экран (ноутбук уходит в сон), и включает обратно при пробуждении. По умолчанию только на батарее; выключенный вручную Bluetooth не трогается. Если адаптер отвалился и не вернулся за минуту, модуль поднимает его без перезагрузки: сам или кнопкой «Поднять Bluetooth» в меню. |
| **Copilot Auto Delete** | Windows 11 Home сама ставит Copilot заново. Модуль проверяет это при входе и раз в N часов (в фоне ничего не висит) и удаляет приложение и его заготовку. |
| **Отчёты** | Один лог для всего: строки утилиты и модулей плюс важные события Windows — сбои и синие экраны, WHEA, сбросы видеодрайвера, ошибки диска, USB, Bluetooth и Wi-Fi (MediaTek MT7921), питание, сон и гибернация с их длительностью, обновления Windows и драйверов, падения программ. Повторы схлопываются в одну строку. |
| **Очистка мусора** | `%TEMP%`, `C:\Windows\Temp`, распакованные установщики драйверов AMD/NVIDIA, кэш доставки обновлений, прошивки iPhone (.ipsw). Можно сначала посчитать, сколько освободится. Отдельно — `DISM /StartComponentCleanup`. |

Ещё в меню: светлая и тёмная тема, автозапуск с Windows, «Об утилите» с версией и описанием каждого модуля. Все настройки меняются из меню. Все они хранятся в одном файле `settings.psd1` в папке утилиты, по разделу на модуль. При первом запуске файл создаётся со значениями по умолчанию.

## Требования

- Windows 11 (на Windows 10, скорее всего, тоже заработает, но интерфейс будет без скруглений; не проверялось).
- Windows PowerShell 5.1: он встроен в Windows, ставить ничего не нужно.
- Права администратора: утилита работает через Планировщик заданий с наивысшими правами.
- Ноутбук ASUS.
- Установленный и запущенный [G-Helper](https://github.com/seerge/g-helper) с горячими клавишами режимов по умолчанию (Ctrl+Shift+Alt+F16/F17/F18). Через него модуль Auto Mode переключает режимы.

Проверено только на одном ноутбуке — TUF Gaming A17 FA706QM. На других ноутбуках ASUS, которые поддерживает G-Helper, всё должно работать так же. Модули «Отчёты», «Очистка», Bluetooth Helper и Copilot Auto Delete от G-Helper не зависят и работают на любом компьютере с Windows.

## Установка

<a href="https://github.com/andy-spkn/laptop-helper-toolkit/releases/latest/download/Laptop-Helper-Toolkit.zip"><img src="docs/download.png" width="230" alt="Download"></a>

1. Скачайте архив последней версии кнопкой выше и распакуйте его.
2. Скопируйте папку `Laptop Helper Toolkit` из архива в `C:\Program Files`.
3. Дважды щёлкните **`Install and Run.cmd`** в папке `C:\Program Files\Laptop Helper Toolkit` и подтвердите запрос прав администратора. Откроется окно установки: оно снимет с файлов пометку «скачано из интернета», создаст задачу «Laptop Helper Toolkit» (запуск при входе в Windows) и запустит утилиту. В конце должно появиться «Готово», окно закрывается по Enter.

   Если Windows предупредит о файле из интернета, нажмите «Подробнее» → «Выполнить в любом случае». Тот же результат без `.cmd` — в **Терминале (Администратор)**:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\Program Files\Laptop Helper Toolkit\Laptop-Helper-Toolkit.ps1' -Install
   ```
4. У часов появится оранжевый значок с шестерёнкой. Если его не видно, нажмите `^` и перетащите значок на панель задач.
5. В меню значка включите нужные модули: «G-Helper Auto Mode», «Bluetooth Helper» и «Copilot Auto Delete» → «Установить и запустить». «Отчёты» и «Очистка мусора» работают сразу.

## Обновление

1. Меню значка → «Закрыть утилиту».
2. Скачайте [архив последней версии](https://github.com/andy-spkn/laptop-helper-toolkit/releases/latest/download/Laptop-Helper-Toolkit.zip) и скопируйте папку `Laptop Helper Toolkit` из него в `C:\Program Files` с заменой файлов. Ваш `settings.psd1` и лог не затрутся: в архиве их нет.
3. Дважды щёлкните `Install and Run.cmd`: он увидит новую версию и сам предложит установку (или выполните команду `-Install` из шага 3 установки).

С версии 2026.12.28.13 три модуля называются иначе: G-Helper Energy Saver теперь **G-Helper Auto Mode**, Bluetooth Sleep — **Bluetooth Helper**, Copilot Blocker — **Copilot Auto Delete**. При обновлении их задачи и настройки переносятся сами.

Если утилиту закрыли из меню, тот же `Install and Run.cmd` просто запускает её снова — без запроса прав, когда установка не нужна.

## Удаление

1. В меню значка удалите задачи модулей: модуль → «Удалить задачу...».
2. В Терминале (Администратор):

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\Program Files\Laptop Helper Toolkit\Laptop-Helper-Toolkit.ps1' -Uninstall
   ```

3. Удалите папку `C:\Program Files\Laptop Helper Toolkit`.

## Что важно знать

- **Утилита работает с правами администратора** и создаёт задачи в Планировщике. Прежде чем запускать, загляните в код: это обычные `.ps1`, всё читается.
- **Очистка мусора** никогда не трогает «Загрузки», хранилище драйверов (DriverStore), резервную копию iPhone, `hiberfil.sys` и `pagefile.sys`. Файлы моложе часа и открытые в программах пропускаются. Корзина и кэши шейдеров по умолчанию выключены.
- **«Очистить лог» с галочкой «Также очистить журналы Windows»** необратимо стирает журналы «Система», «Приложение» и WLAN-AutoConfig в Просмотре событий. Перед этим утилита спрашивает дважды.
- Скрипты не подписаны. Антивирус или SmartScreen может насторожиться — особенно на удаление пакетов Appx и горячие клавиши. Если сомневаетесь, проверьте файлы на VirusTotal.

## Структура

```
src/
  Install and Run.cmd                        запуск двойным щелчком: установка, обновление или запуск
  Laptop-Helper-Toolkit.ps1                  значок, меню, окна, установка
  GHelper-AutoMode/GHelper-AutoMode.ps1
  Bluetooth-Helper/Bluetooth-Helper.ps1
  Copilot-AutoDelete/Copilot-AutoDelete.ps1
  Reports/Reports.ps1
  Clean-Junk/Clean-Junk.ps1
  Common/Common.ps1                          общее для модулей: запись в лог и чтение настроек
```

После установки рядом появятся `settings.psd1` (все настройки) и папка `Logs` с единым логом `Laptop-Helper-Toolkit.log`.

## Лицензия

[MIT](LICENSE). Используйте как хотите. Гарантий нет: вы запускаете скрипты на свой страх и риск.
