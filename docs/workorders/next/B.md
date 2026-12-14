# B · 让政策成为可复用样板

[共同验收](README.md)。目标是让政策命令独立运行，场景只提交操作、显示结果和请求保存。每单跑 `python tools/run_scenes.py policy`。旧调用仍走 `choose_town_policy` 与 `build_policy_project`。

### ARCH-06　锁定政策写入接口

前置 ARCH-02、04、05。`M/governance/policy_api.gd` 已有 `choose` 和 `build`。保留 `TownPolicy` 的只读预检。补不加载主场景的测试，用可计数的真实库存扣款函数验证回调。禁止在 API 里刷新界面或写盘。

验　爵位未解锁、首次选择、切换第 9 天和第 10 天、39 与 40 金币分别取样。首次不扣款，合格切换只扣 40。预检后扣款拒绝时 `route_id`、`last_switch_day`、工程列表和库存不变。

### ARCH-07　让打开的面板自行响应政策变化

前置 ARCH-06。改 `C/policy.gd` 的 `_refresh_and_save` 及商队、爵位面板的订阅入口。用每局一次的通知传路线、工程和受影响项。保存仍由对局负责，保持先更新状态、再刷新、最后保存的次序。退局释放订阅。

验　关闭两个面板也能切换。分别打开面板、关闭重开、连开两局，核对预览与成交、HUD 金额和每次刷新次数。失败不发成功通知。另跑 `python tools/run_scenes.py policy neighborhood`。

### ARCH-08　把政策从人物读档中移出

前置 ARCH-06。核对 `C/persistence.gd` 的 `_hydrate_people_state_from_data`、`_hydrate_extensions` 和 `C/policy.gd` 的 `_hydrate_policy_from_data`。给政策独立读写函数，只初始化自己的键。新局初始化与读档分开，整档保留未知同级键。

验　先读人物再读政策、反过来各跑一次。加载缺键旧档、未知路线、重复工程和有效工程。两次 JSON 往返后有效数据一致，读档不扣费。跑 `python tools/run_scenes.py policy people save_compat`。

### ARCH-09　对照旧接口和三个受益系统

前置 ARCH-07、08。只改 `T/test_policy_e2e.*` 和测试样本。用同一份输入分别跑 API 与旧入口，比较状态、返回字段和真实代价。检查 `C/production.gd`、`market.gd`、`research.gd` 的调用位置，记录倍率在哪里相乘。

验　工程木材 30、石材 20、蓝图 1，重复建造不再扣。倍率从 1.15 到 1.25。切换后旧工程保留，仅激活当前路线。核对农田冬季停产、商队四舍五入与在研进度。提交改前后数值和截图。

### ARCH-10　确定后续模块交接格式

前置 ARCH-09。将政策试点实际签名、状态归属、调用方、存档键、失败行为、依赖边和回退位置写入代码地图。以库存的满仓入库为第二个示例，说明哪些字段交给表现层。

验　另一位执行者只看模板能指出预览与提交的区别、怎么跑测试、怎样回退。核对所有链接和真实符号。不要创建未被调用的模板脚本。
