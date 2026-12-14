# C · 各玩法共用的对局能力

[共同验收](README.md)。目标是库存只扣一次、跨日只结一次、写盘结果可知。保留旧签名和同一份对局状态。新增代码先做一条真实调用，再扩到其他入口。

### ARCH-11　库存只由一处写

前置 ARCH-10。从 `C/inventory.gd` 的 `has_enough_resources`、`_consume_resources` 和 `add_resource` 提取 `M/inventory/inventory_api.gd`。约定 `deposit` 返回收到量和剩余量，`debit` 多项先验后扣。保留原金币、蓝图例外和飘字入口。盘点直接改 `resources` 的调用方，分批切换。

验　容量 100、现有 98、入库 5 得 2 和 3。金币和蓝图不受上限影响。木材够而石材少 1 时两者都不扣。满仓待领奖励腾位后只发一次。跑 `python tools/run_scenes.py policy events outpost`，记录剩余直接写入点。

### ARCH-12　分开现实时间和模拟时间

前置 ARCH-10。从主入口 `_process`、`C/calendar.gd` 和 `C/hud_refresh.gd` 核对倍速与日历。`game/core/clock/` 只接现实秒数、倍速和原日历进度，返回模拟秒数和依次跨过的日界。先保持每一天原有业务调用位置，不能二次乘倍速。

验　从第 1 天零进度起，1 倍 84 秒和 3 倍 28 秒都跨 3 天。第 5 天末跨季一次。暂停时镜头与界面可响应，生产和日历不走。测拆成多帧与一次跨日的边界。跑 `python tools/run_scenes.py festivals director`。

### ARCH-13　把日结按顺序登记

前置 ARCH-12。保留 `C/events.gd::_on_new_day_settled` 入口。对局装配按待领奖励、到货、条约、分镇、家庭、节日、回访、外交信、周期事件的顺序登记回调。保留 `last_day` 去重和 `is_settling_new_day`。不要在中间存半天结果。

验　选同日有到货、缺粮、条约和回访的档，逐项对比调用顺序和库存。重复同一日、跨季、重载各一次。回访或外交信占用后仍遵循现有普通信规则。跑 `python tools/run_scenes.py outpost diplomacy households festivals director events`。

### ARCH-14　分离存档版本和写盘结果

前置 ARCH-08、10。入口为 `C/persistence.gd`、`game/pillowfort/storage.gd`。把副本迁移、模块数据恢复、编号连接和最终写盘分开。保留 `GameData.SAVE_KEY`、`schemaVersion`、`extensions`。本地与 Web 都检查保存结果。关窗的同步回调仍按原约定返回字典。

验　7 版、8 版、未知同级键、更高版本、损坏样本分别跑。未知新格式不得覆盖原档。模拟写盘拒绝，界面不能显示已保存。重开进程核对最后成功的版本。检查 Web 单键 64 KiB、合计 256 KiB 的边界，未连真实桥接单列。跑 `python tools/run_scenes.py save_compat policy households`。

### ARCH-15　统一第一次跨模块操作

前置 ARCH-11、13。先把 `ChoosePolicy` 走通。`game/app/` 接操作者、请求编号、路线和当前步骤。查询只取副本，命令重验后同步提交，成功发 `PolicyChanged`。旧按钮、AI 与测试共用入口。去重记录属于本局，有明确保留范围。界面响应不能再扣一次。

验　同一请求连发两次，只扣一次钱、发一次通知。相同编号不同内容应拒绝。预览后余额变化会重验。监听器提出第二个操作时排到下一阶段。换新局后不沿用旧记录。跑 `python tools/run_scenes.py policy events`。

### ARCH-16　稳定编号与独立随机序列

前置 ARCH-12、14。盘点 `C/residents.gd`、`terrain.gd`、`events.gd`、`pets.gd` 和 `scene_state.gd`。将持久编号与运行时节点编号分开。地图、天气、居民、经济和剧情按世界种子分流，存每条流的进度。旧世界地形保持原生成公式。

验　同一档连续运行与中途重载，比较未来十次天气。多抽一次宠物随机数不影响天气。居民离镇、接回、再出生不重号。不同世界独立。跑 `python tools/run_scenes.py people outpost pets landmarks`。
