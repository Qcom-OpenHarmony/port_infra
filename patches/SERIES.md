# Upstream OHOS Patch Series (`patches/SERIES.md`)

所有对远端 `/home/ohctf/qcom_oplus_oh7` 上游仓库的最小化改动**必须**以 `git format-patch` 形式保存在本目录对应的相对路径下，并登记在此表。
严禁在远端上游仓留下未登记的脏改动。

| 序号 | 目标上游仓（相对 OHOS 根路径） | 补丁文件 | 用途说明 | 基于上游分支/Commit | 状态 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| 01 | `developtools/hdc` | `patches/developtools/hdc/0001-hdc-allow-os_account-deps-when-build_selinux-false.patch` | 修复 `build_selinux=false` 时 `hdcd` 缺少 `os_account` 依赖导致 `os_account_manager.h` 找不到 | `OpenHarmony-7.0-Release` (`0f94395254cd`) | Active |
| 02 | `base/startup/appspawn` | `patches/base/startup/appspawn/0001-appspawn-guard-selinux-helpers-with-WITH_SELINUX.patch` | 修复 `build_selinux=false` 时 `appspawn_adapter.cpp` 未用 `WITH_SELINUX` 保护 SELinux 符号 | `OpenHarmony-7.0-Release` (`6b125a2576fb`) | Active |
| 03 | `third_party/toybox` | `patches/third_party/toybox/0001-toybox-fix-mdev-misleading-indentation.patch` | 修复 `mdev.c` 的 `-Werror,-Wmisleading-indentation` 缩进告警 | `OpenHarmony-7.0-Release` (`6e7d558fe7bf`) | Active |
| 04 | `base/update/updater` | `patches/base/update/updater/0001-flashd-define-UPDATER_MODE-when-build_selinux-false.patch` | 修复 `build_selinux=false` 时 `libflashd` 缺少 `UPDATER_MODE` 导致 `updater` 链接失败 | `OpenHarmony-7.0-Release` (`ac42d4d655e1`) | Active |
| 05 | `base/sensors/sensor` | `patches/base/sensors/sensor/0001-sensor-fix-ReadFromParcel-float-field-order.patch` | 修复 `Sensor::ReadFromParcel` 与 `Marshalling` 中 `maxRange_`/`resolution_`/`power_` 读取顺序错位导致传感器元数据异常 | `OpenHarmony-7.0-Release` (`03b0a1b0a5e5`) | Active |
| 06 | `base/sensors/sensor` | `patches/base/sensors/sensor/0002-sensor_napi-export-isLocalSensor-boolean-and-RV-vari.patch` | 补齐 `ConvertToSensorInfo` 的 `isLocalSensor` 布尔字段，并将 `GAME_ROTATION_VECTOR`/`GEOMAGNETIC_ROTATION_VECTOR` 加入 NAPI 属性表 | `OpenHarmony-7.0-Release` (`03b0a1b0a5e5`) | Active |
| 07 | `base/sensors/sensor` | `patches/base/sensors/sensor/0003-sensor_service-check-stored-event-mode-in-ReportOnCh.patch` | 修复 `ReportOnChangeData` 因 `SensorService::sensorMap_` 未设置 `SENSOR_ON_CHANGE` 标志导致多订阅者拿不到已缓存状态（如霍尔）的问题 | `OpenHarmony-7.0-Release` (`03b0a1b0a5e5`) | Active |
| 08 | `base/sensors/sensor` | `patches/base/sensors/sensor/0004-sensor_hdi_connection-disable-ENG-stub-mock-sensor-i.patch` | 禁用 `BUILD_VARIANT_ENG` 注入的 4 个无硬件假传感器（`default_color`/`default_sar`/`default_headPosture`/`default_proximity1`） | `OpenHarmony-7.0-Release` (`03b0a1b0a5e5`) | Active |
| 09 | `drivers/peripheral` | `patches/drivers/peripheral/0001-display_composer_service-store-vBlankCb-per-devId.patch` | 修复多屏（主屏 + 外接 DP）同时注册 VBlank 回调时单个 `vBlankCb_` 覆盖释放主屏 `IVBlankCallback` 导致 `composer_host` UAF 崩溃 | `OpenHarmony-7.0-Release` (`141a70d855`) | Active |
