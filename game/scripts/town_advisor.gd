## Godot 4.5+ · res://scripts/town_advisor.gd
## Usage: TownAdvisor.build(scene, tab_vbox) when the "镇务" tab is built; TownAdvisor.cancel(scene) when it closes.
## Runtime: Godot 4.8 GDScript UI, preloads intelligence/tasks/{planning,diplomacy,story_director}.gd.
## Does: Four offline advisor actions on live game data:
##   LLM-13 bakery branch advice (read-only proposal, no build/payment),
##   LLM-14 treaty draft + player confirmation through C/diplomacy.gd dedup,
##   LLM-15 solvable scholar-plant quest through C/director.gd + existing inbox,
##   LLM-16 natural-language build preview + confirmation through C/placement.gd.
## Does not: Open network connections, write saves, mutate resources/cells before a confirmed action,
##   fabricate missing financial reports, or bypass the existing controller entry points.
class_name TownAdvisor
extends RefCounted

const PlanningTask = preload("res://intelligence/tasks/planning.gd")
const DiplomacyTask = preload("res://intelligence/tasks/diplomacy.gd")
const BuildingsCatalog = preload("res://content/buildings.gd")
const IconsCatalog = preload("res://content/icons.gd")
const TownCatalog = preload("res://content/town.gd")

const PLANT_TYPES: Array[String] = ["berry", "wood"]
const PLANT_SCAN_RADIUS: int = 14
const PLANT_CATALOG_LIMIT: int = 10
const STORY_SEASONS: Array[int] = [0, 1]
const EMPTY_CELL := Vector2i(2147483647, 2147483647)

## Per-controller transient UI/advisory state. Keyed by instance id and validated by weakref.
static var _states: Dictionary = {}


# ============================================================================
# Public entry points used by the "镇务" modal tab.
# ============================================================================

static func build(controller: Node, container: VBoxContainer) -> void:
	if controller == null or not is_instance_valid(controller):
		return
	if container == null or not is_instance_valid(container):
		return
	var st: Dictionary = _state(controller)
	_clear_owned_children(container)

	var root := VBoxContainer.new()
	root.name = "TownAdvisorRoot"
	root.set_meta("_town_advisor_owned", true)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 10)
	container.add_child(root)

	var ui: Dictionary = {"root": root}
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)

	var title := Label.new()
	title.text = "镇务顾问"
	UITheme.style_title_label(title, 18, Color(1.0, 0.90, 0.48), 2)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var refresh_btn := Button.new()
	refresh_btn.name = "AdvisorRefreshBtn"
	refresh_btn.text = "刷新"
	refresh_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(refresh_btn, "compact")
	refresh_btn.pressed.connect(func() -> void:
		if not is_instance_valid(controller):
			return
		SfxManager.play_sfx("click", 0.04, -3.0)
		_refresh_all(controller)
	)
	header.add_child(refresh_btn)
	root.add_child(header)

	var summary := _make_wrap_label()
	summary.name = "AdvisorSummary"
	root.add_child(summary)
	ui["summary"] = summary

	_build_business_section(controller, root, ui)
	_build_diplomacy_section(controller, root, ui)
	_build_story_section(controller, root, ui)
	_build_plan_section(controller, root, ui)

	st["ui"] = ui
	st["container_ref"] = weakref(container)
	_refresh_all(controller)


static func cancel(controller: Node) -> void:
	if controller == null or not is_instance_valid(controller):
		return
	if controller.has_method("cancel_ai_build_plan"):
		controller.cancel_ai_build_plan()
	var st: Dictionary = _state(controller)
	st["diplo_draft"] = {}
	st["diplo_request_id"] = ""
	st["build_result"] = {}
	st["build_plan_id"] = ""
	st["build_prompt"] = ""
	st["last_message"] = "镇务面板已关闭，未确认的建造预览已取消。"
	if _ui_ready(st):
		_refresh_all(controller)


## Optional helper for hosts that keep the tab alive and want fresh live numbers.
static func refresh(controller: Node) -> void:
	if controller == null or not is_instance_valid(controller):
		return
	_refresh_all(controller)


# ============================================================================
# LLM-13: enterprise / investor bakery branch advice.
# ============================================================================

## Builds a read-only branch proposal from live gold, stock, trade records, and bakery cost.
## Never constructs, charges, or invents a quarterly financial report.
static func prepare_business_advice(controller: Node) -> Dictionary:
	var st: Dictionary = _state(controller)
	var gold: int = int(controller.resources.get("gold", 0))
	var flour: int = int(controller.resources.get("flour", 0))
	var bread: int = int(controller.resources.get("ration", 0))
	var orders: int = 0
	var trades_v: Variant = controller.get("trade_records")
	if trades_v is Array:
		orders = (trades_v as Array).size()

	var bdef: Dictionary = BuildingsCatalog.BUILDINGS.get("bakery", {})
	var bcost: Dictionary = bdef.get("cost", {})
	var gold_cost: int = int(bcost.get("gold", 0))
	var wood_cost: int = int(bcost.get("wood", 0))
	var stone_cost: int = int(bcost.get("stone", 0))
	var plot_cell: Vector2i = _find_vacant_plot(controller)
	var cell_key: String = "" if plot_cell == EMPTY_CELL else str(plot_cell)
	var plot_ok: bool = plot_cell != EMPTY_CELL

	var fact_ids: Array[String] = [
		"ent_cash:%d" % gold,
		"ent_flour:%d" % flour,
		"ent_bread:%d" % bread,
		"ent_trades:%d" % orders,
	]
	if plot_ok:
		fact_ids.append("ent_plot:%s" % cell_key)

	var company: Dictionary = {
		"company_id": "GL01",
		"name": "金麦食品",
		"sector": "food",
		"cash": gold,
		"inventory": {"flour": flour, "ration": bread},
		"public_orders_count": orders,
	}
	# No public quarterly report exists in this project. Passing no revenue/profit fields keeps
	# the investor view honest instead of manufacturing figures.
	var investor_view: Dictionary = PlanningTask.build_investor_view(company, false)
	var investor_facts: Array[String] = []
	for k in investor_view.keys():
		investor_facts.append("pub_%s:%s" % [str(k), str(investor_view[k])])

	var material_shortage: Array[String] = []
	if int(controller.resources.get("wood", 0)) < wood_cost:
		material_shortage.append("木材缺 %d（需 %d，现有 %d）" % [wood_cost - int(controller.resources.get("wood", 0)), wood_cost, int(controller.resources.get("wood", 0))])
	if int(controller.resources.get("stone", 0)) < stone_cost:
		material_shortage.append("石料缺 %d（需 %d，现有 %d）" % [stone_cost - int(controller.resources.get("stone", 0)), stone_cost, int(controller.resources.get("stone", 0))])

	var base: Dictionary = {
		"ok": false,
		"company_id": "GL01",
		"goal": "open_branch",
		"requires_confirm": false,
		"executed_construction": false,
		"reason": "",
		"invalidation_reason": "",
		"invalidation_conditions": [
			"target_cell_occupied",
			"cash_plus_financing_below_plot_cost",
			"financing_revoked",
		],
		"fact_ids": fact_ids,
		"proposal": {},
		"plot_cell": cell_key,
		"plot_cost_gold": gold_cost,
		"plot_cost_full": {"gold": gold_cost, "wood": wood_cost, "stone": stone_cost},
		"material_shortage": material_shortage,
		"technology_unlocked": bool(controller.is_building_unlocked("bakery")),
		"enterprise_fact_ids": fact_ids.duplicate(),
		"investor_fact_ids": investor_facts,
		"investor_view": investor_view,
		"financial_report_status": "未公开（本局没有季度财报；不编造营收/利润，也不向投资者展示内部销量）",
	}

	if not plot_ok:
		base["reason"] = "镇中心附近没有可用空地，暂不生成分店建议。"
		base["invalidation_reason"] = "no_vacant_plot"
		st["business"] = base
		return base

	var world_state: Dictionary = {
		"plot_quote": {
			"cell": cell_key,
			"cost": gold_cost,
			"wood": wood_cost,
			"stone": stone_cost,
		},
		"occupied_cells": {},
		"source_fact_ids": fact_ids,
	}
	var financing_state: Dictionary = {"requested": false, "approved": false, "amount": 0}
	var res: Dictionary = PlanningTask.propose_branch_expansion(company, world_state, financing_state)
	for k in base.keys():
		if not res.has(k):
			res[k] = base[k]
	res["plot_cell"] = cell_key
	res["plot_cost_gold"] = gold_cost
	res["plot_cost_full"] = {"gold": gold_cost, "wood": wood_cost, "stone": stone_cost}
	res["material_shortage"] = material_shortage
	res["technology_unlocked"] = bool(controller.is_building_unlocked("bakery"))
	res["enterprise_fact_ids"] = fact_ids.duplicate()
	res["investor_fact_ids"] = investor_facts
	res["investor_view"] = investor_view
	res["investor_public_news"] = false
	res["financial_report_status"] = "未公开（本局没有季度财报；不编造营收/利润，也不向投资者展示内部销量）"
	res["financing_status"] = "融资尚未开放；这里只提示筹资，不会生成付款记录"
	res["executed_construction"] = false
	st["business"] = res
	return res


# ============================================================================
# LLM-14: diplomacy draft and confirmed three-day treaty.
# ============================================================================

## Drafts through the existing DiplomacyTask using live faction relation and stock.
## request_id is stable for this draft; a confirmed id is kept in _states for replay protection.
static func prepare_diplomacy_draft(controller: Node, faction_id: String, clause_type: String = "three_day_treaty") -> Dictionary:
	var st: Dictionary = _state(controller)
	if faction_id.is_empty():
		return {"ok": false, "reason": "no_faction_selected", "executable": false, "final_text": ""}
	st["diplo_seq"] = int(st.get("diplo_seq", 0)) + 1
	var req_id: String = "advisor_diplo_%d_%d_%d" % [
		int(controller.ai_session_id),
		int(controller.total_days_survived),
		int(st["diplo_seq"]),
	]
	var draft: Dictionary = DiplomacyTask.draft_negotiation(
		faction_id,
		clause_type,
		controller.diplomacy_state,
		controller.resources,
		true
	)
	draft["request_id"] = req_id
	draft["requested_day"] = int(controller.total_days_survived)
	draft["clause_type"] = clause_type
	st["diplo_draft"] = draft
	st["diplo_request_id"] = req_id
	return draft


## Confirms the current draft through C/diplomacy.confirm_ai_negotiated_treaty.
## Revalidates relation and stock at commit time; duplicate request ids never sign twice.
static func confirm_diplomacy(controller: Node, request_id: String = "") -> Dictionary:
	var st: Dictionary = _state(controller)
	var draft: Dictionary = st.get("diplo_draft", {}) if st.get("diplo_draft") is Dictionary else {}
	if draft.is_empty():
		return {"ok": false, "reason": "no_active_draft"}
	var rid: String = request_id if not request_id.is_empty() else str(st.get("diplo_request_id", ""))
	if rid.is_empty():
		return {"ok": false, "reason": "missing_request_id"}
	var settled: Dictionary = st.get("diplo_settled", {}) if st.get("diplo_settled") is Dictionary else {}
	if settled.has(rid):
		return {"ok": false, "reason": "duplicate_treaty_request"}
	var res: Dictionary = controller.confirm_ai_negotiated_treaty(draft, rid, settled)
	if bool(res.get("ok", false)):
		settled[rid] = true
		st["diplo_settled"] = settled
		st["diplo_draft"] = {}
		st["diplo_request_id"] = ""
		res["request_id"] = rid
		res["draft_text"] = str(draft.get("final_text", ""))
	return res


# ============================================================================
# LLM-15: director quest grounded in actual reachable plant nodes.
# ============================================================================

## Proposes one scholar-plant letter only when live season, reachable nodes, resident and reward
## all exist. Publishing goes through C/director.propose_and_enqueue_ai_story, which keeps the
## original director cooldown, inbox cap and source-key dedup.
static func propose_story(controller: Node) -> Dictionary:
	var st: Dictionary = _state(controller)
	var center: Vector2i = controller._world_to_cell(controller.get_town_center_pos())
	var catalog: Array[Dictionary] = _collect_plant_catalog(controller, center)
	var resident: Node2D = _first_in_town_villager(controller)
	var reward_count: int = int(controller.resources.get("blueprint", 0))
	var base: Dictionary = {
		"ok": false,
		"published": false,
		"fallback_to_director": true,
		"reason": "",
		"catalog_count": catalog.size(),
		"plants": catalog.duplicate(true),
		"resident_id": int(resident.get("resident_id")) if resident != null else 0,
		"season_index": int(controller.season_index),
		"reward_pool": {"blueprint": reward_count},
		"event_id": "scholar_botany",
		"source_key": "",
	}

	if resident == null:
		base["reason"] = "镇内没有可派遣的居民，本次不发布委托。"
		st["story_result"] = base
		return base
	if catalog.size() < 3:
		base["reason"] = "镇中心附近只有 %d 处可采植物，不足 3 处，本次不发布委托。" % catalog.size()
		st["story_result"] = base
		return base

	var pools: Dictionary = controller.build_ai_story_pools(catalog, {"blueprint": reward_count})
	var required_ids: Array[String] = []
	var visible_plants: Array[Dictionary] = []
	var plants_by_id: Dictionary = pools.get("plants_by_id", {}) if pools.get("plants_by_id") is Dictionary else {}
	for p in catalog:
		var pid: String = str(p.get("id", ""))
		var pinfo: Dictionary = plants_by_id.get(pid, {}) if plants_by_id.get(pid) is Dictionary else {}
		if not bool(pinfo.get("reachable", false)):
			continue
		required_ids.append(pid)
		visible_plants.append({
			"id": pid,
			"cell": p.get("cell", Vector2i.ZERO),
			"resource_type": str(p.get("resource_type", "")),
			"reachable": true,
		})
		if required_ids.size() >= 3:
			break

	base["reachable_plants"] = visible_plants
	if required_ids.size() < 3:
		base["reason"] = "可达植物只有 %d 处，不足 3 处，本次不发布委托。" % required_ids.size()
		st["story_result"] = base
		return base

	var resident_id: int = int(resident.get("resident_id"))
	var source_key: String = "advisor_story:%d:%d:%d" % [
		int(controller.ai_session_id),
		int(controller.total_days_survived),
		resident_id,
	]
	base["source_key"] = source_key
	base["resident_id"] = resident_id
	var spec: Dictionary = {
		"event_id": "scholar_botany",
		"resident_id": resident_id,
		"allowed_seasons": STORY_SEASONS.duplicate(),
		"required_plants": required_ids,
		"reward_id": "blueprint",
		"reward_amt": 1,
	}
	var res: Dictionary = controller.propose_and_enqueue_ai_story(pools, spec, source_key, false)
	base["ok"] = bool(res.get("ok", false))
	base["published"] = bool(res.get("ok", false))
	base["fallback_to_director"] = bool(res.get("fallback_to_director", false))
	base["reason"] = str(res.get("reason", ""))
	base["instance_id"] = int(res.get("instance_id", -1))
	base["event_id"] = str(res.get("event_id", "scholar_botany"))
	if not bool(res.get("ok", false)):
		var pending: Array = controller.event_state.get("pending", [])
		if base["reason"] == "duplicate_source_key" or controller.has_method("_has_event_source_key") and bool(controller._has_event_source_key(source_key)):
			base["reason"] = "本日同一居民的委托已经投递过，不重复进信。"
		elif pending.size() >= int(controller.EVENT_PENDING_CAP):
			base["reason"] = "信箱已满（%d/%d），本次不发布委托。" % [pending.size(), int(controller.EVENT_PENDING_CAP)]
	st["story_result"] = base
	return base


# ============================================================================
# LLM-16: natural-language build preview and confirmed construction.
# ============================================================================

## Extracts constraints locally (no model call) and builds a read-only preview through
## C/placement.preview_ai_build_plan. No cell or resource changes happen here.
static func preview_build(controller: Node, natural_prompt: String) -> Dictionary:
	var prompt: String = natural_prompt.strip_edges()
	if prompt.is_empty():
		return {"ok": false, "reason": "empty_prompt", "invalidated": false}
	var plan: Dictionary = controller.preview_ai_build_plan(prompt)
	var st: Dictionary = _state(controller)
	st["build_result"] = plan
	st["build_prompt"] = prompt
	st["build_plan_id"] = str(plan.get("plan_id", "")) if bool(plan.get("ok", false)) else ""
	return plan


## Confirms only the previewed plan id. The controller re-reads live cells/resources and rejects
## occupied, resource-short, session-changed or already-confirmed plans before any mutation.
static func confirm_build(controller: Node, plan_id: String = "") -> Dictionary:
	var st: Dictionary = _state(controller)
	var pid: String = plan_id
	if pid.is_empty():
		pid = str(st.get("build_plan_id", ""))
	if pid.is_empty():
		return {"ok": false, "reason": "no_active_plan", "invalidated": true}
	var res: Dictionary = controller.confirm_ai_build_plan(pid)
	if bool(res.get("ok", false)):
		var plan: Dictionary = st.get("build_result", {}) if st.get("build_result") is Dictionary else {}
		var settled: Dictionary = st.get("build_settled", {}) if st.get("build_settled") is Dictionary else {}
		settled[str(plan.get("request_id", pid))] = true
		st["build_settled"] = settled
		st["build_plan_id"] = ""
		st["build_prompt"] = ""
		st["last_message"] = "已确认建造 %d 格。" % int(res.get("built_count", 0))
	else:
		# Stale previews must not stay armed. Re-preview starts a new plan id.
		if bool(res.get("invalidated", false)) and controller.has_method("cancel_ai_build_plan"):
			controller.cancel_ai_build_plan()
			st["build_plan_id"] = ""
			st["build_prompt"] = ""
		st["last_message"] = "建造未执行：%s" % _reason_text(res.get("reason", "rejected"))
	return res


static func cancel_build(controller: Node) -> Dictionary:
	var res: Dictionary = controller.cancel_ai_build_plan()
	var st: Dictionary = _state(controller)
	st["build_result"] = {}
	st["build_plan_id"] = ""
	st["build_prompt"] = ""
	return res


# ============================================================================
# UI construction and refresh.
# ============================================================================

static func _build_business_section(controller: Node, root: VBoxContainer, ui: Dictionary) -> void:
	var section: Dictionary = _add_section(
		root,
		"经营建议 · 面包分店",
		"读取现局金币、面粉、面包、成交记录和面包房报价；只给草案，不建造、不付款。"
	)
	var info := _make_wrap_label()
	info.name = "AdvisorBusinessInfo"
	section["body"].add_child(info)

	var btn := Button.new()
	btn.name = "AdvisorBusinessBtn"
	btn.text = "生成经营建议"
	btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(btn, "compact")
	btn.pressed.connect(func() -> void:
		if not is_instance_valid(controller):
			return
		SfxManager.play_sfx("click", 0.04, -3.0)
		prepare_business_advice(controller)
		_render_business(controller)
	)
	section["body"].add_child(btn)

	var result := _make_wrap_label()
	result.name = "AdvisorBusinessResult"
	section["body"].add_child(result)
	ui["business_info"] = info
	ui["business_result"] = result
	ui["business_btn"] = btn


static func _build_diplomacy_section(controller: Node, root: VBoxContainer, ui: Dictionary) -> void:
	var section: Dictionary = _add_section(
		root,
		"外交谈判 · 三日条约",
		"只允许现有聚落和可执行条款；草案可改，确认时重查关系和库存，签字当天不扣款。"
	)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	section["body"].add_child(row)

	var faction_opt := OptionButton.new()
	faction_opt.name = "AdvisorDiploFaction"
	faction_opt.focus_mode = Control.FOCUS_NONE
	faction_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(faction_opt)

	var clause_opt := OptionButton.new()
	clause_opt.name = "AdvisorDiploClause"
	clause_opt.focus_mode = Control.FOCUS_NONE
	clause_opt.add_item("三日物资条约")
	clause_opt.set_item_metadata(0, "three_day_treaty")
	clause_opt.add_item("贸易权（仅表达愿望）")
	clause_opt.set_item_metadata(1, "trade_rights_wish")
	row.add_child(clause_opt)

	var draft_btn := Button.new()
	draft_btn.name = "AdvisorDiploDraftBtn"
	draft_btn.text = "起草"
	draft_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(draft_btn, "compact")
	row.add_child(draft_btn)

	var confirm_btn := Button.new()
	confirm_btn.name = "AdvisorDiploConfirmBtn"
	confirm_btn.text = "确认签署"
	confirm_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(confirm_btn, "primary")
	row.add_child(confirm_btn)

	var info := _make_wrap_label()
	info.name = "AdvisorDiploInfo"
	section["body"].add_child(info)
	var result := _make_wrap_label()
	result.name = "AdvisorDiploResult"
	section["body"].add_child(result)

	draft_btn.pressed.connect(func() -> void:
		if not is_instance_valid(controller):
			return
		SfxManager.play_sfx("click", 0.04, -3.0)
		var fid: String = _selected_option_meta(faction_opt)
		var clause: String = _selected_option_meta(clause_opt)
		if fid.is_empty():
			_render_diplomacy(controller)
			return
		prepare_diplomacy_draft(controller, fid, clause)
		_render_diplomacy(controller)
	)
	confirm_btn.pressed.connect(func() -> void:
		if not is_instance_valid(controller):
			return
		SfxManager.play_sfx("click", 0.04, -3.0)
		confirm_btn.disabled = true
		var res: Dictionary = confirm_diplomacy(controller)
		_render_diplomacy(controller)
		_render_summary(controller)
		if not bool(res.get("ok", false)):
			SfxManager.play_sfx("error", 0.05, -3.0)
	)
	faction_opt.item_selected.connect(func(_idx: int) -> void:
		if is_instance_valid(controller):
			_sync_diplomacy_controls(controller)
	)
	ui["diplo_faction"] = faction_opt
	ui["diplo_clause"] = clause_opt
	ui["diplo_draft_btn"] = draft_btn
	ui["diplo_confirm_btn"] = confirm_btn
	ui["diplo_info"] = info
	ui["diplo_result"] = result


static func _build_story_section(controller: Node, root: VBoxContainer, ui: Dictionary) -> void:
	var section: Dictionary = _add_section(
		root,
		"剧情委托 · 学者采集",
		"只组合现局可达植物、在镇居民、季节和奖励；没有合适候选时不会发布委托。"
	)
	var info := _make_wrap_label()
	info.name = "AdvisorStoryInfo"
	section["body"].add_child(info)

	var btn := Button.new()
	btn.name = "AdvisorStoryBtn"
	btn.text = "安排学者采集"
	btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(btn, "compact")
	btn.pressed.connect(func() -> void:
		if not is_instance_valid(controller):
			return
		SfxManager.play_sfx("click", 0.04, -3.0)
		propose_story(controller)
		_render_story(controller)
		_render_summary(controller)
	)
	section["body"].add_child(btn)

	var result := _make_wrap_label()
	result.name = "AdvisorStoryResult"
	section["body"].add_child(result)
	ui["story_info"] = info
	ui["story_result"] = result
	ui["story_btn"] = btn


static func _build_plan_section(controller: Node, root: VBoxContainer, ui: Dictionary) -> void:
	var section: Dictionary = _add_section(
		root,
		"建造规划 · 自然语言",
		"落位、容量、成本、工期和冲突都由本局规则计算。确认前不占地、不扣料。"
	)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	section["body"].add_child(row)

	var input := LineEdit.new()
	input.name = "AdvisorBuildInput"
	input.text = "北区临河、保留森林、容纳 30 人"
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.focus_mode = Control.FOCUS_ALL
	row.add_child(input)

	var preview_btn := Button.new()
	preview_btn.name = "AdvisorBuildPreviewBtn"
	preview_btn.text = "预览"
	preview_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(preview_btn, "compact")
	row.add_child(preview_btn)

	var confirm_btn := Button.new()
	confirm_btn.name = "AdvisorBuildConfirmBtn"
	confirm_btn.text = "确认建造"
	confirm_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(confirm_btn, "primary")
	confirm_btn.disabled = true
	row.add_child(confirm_btn)

	var cancel_btn := Button.new()
	cancel_btn.name = "AdvisorBuildCancelBtn"
	cancel_btn.text = "取消预览"
	cancel_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(cancel_btn, "compact_danger")
	row.add_child(cancel_btn)

	var result := _make_wrap_label()
	result.name = "AdvisorBuildResult"
	section["body"].add_child(result)

	preview_btn.pressed.connect(func() -> void:
		if not is_instance_valid(controller):
			return
		SfxManager.play_sfx("click", 0.04, -3.0)
		preview_build(controller, input.text)
		_render_build(controller)
	)
	confirm_btn.pressed.connect(func() -> void:
		if not is_instance_valid(controller):
			return
		SfxManager.play_sfx("click", 0.04, -3.0)
		confirm_btn.disabled = true
		var res: Dictionary = confirm_build(controller)
		_render_build(controller)
		_render_summary(controller)
		if not bool(res.get("ok", false)):
			SfxManager.play_sfx("error", 0.05, -3.0)
	)
	cancel_btn.pressed.connect(func() -> void:
		if not is_instance_valid(controller):
			return
		SfxManager.play_sfx("click", 0.04, -3.0)
		cancel_build(controller)
		_render_build(controller)
	)
	input.text_changed.connect(func(_text: String) -> void:
		if is_instance_valid(controller):
			_sync_build_controls(controller)
	)
	ui["build_input"] = input
	ui["build_preview_btn"] = preview_btn
	ui["build_confirm_btn"] = confirm_btn
	ui["build_cancel_btn"] = cancel_btn
	ui["build_result"] = result


static func _add_section(root: VBoxContainer, title_text: String, subtitle_text: String) -> Dictionary:
	var panel := PanelContainer.new()
	UITheme.style_panel(panel, "card")
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 6)
	panel.add_child(body)

	var title := Label.new()
	title.text = title_text
	UITheme.style_title_label(title, 15, Color(1.0, 0.90, 0.52), 1)
	body.add_child(title)

	if not subtitle_text.is_empty():
		var sub := Label.new()
		sub.text = subtitle_text
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub.add_theme_font_size_override("font_size", 12)
		sub.add_theme_color_override("font_color", Color(0.80, 0.82, 0.74))
		body.add_child(sub)

	root.add_child(panel)
	return {"panel": panel, "body": body}


static func _make_wrap_label() -> Label:
	var lbl := Label.new()
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", Color(0.92, 0.94, 0.88))
	return lbl


static func _reason_text(reason: Variant) -> String:
	var key: String = str(reason)
	match key:
		"not_met": return "尚未结识该聚落"
		"insufficient_relation": return "关系不足"
		"insufficient_stock": return "库存不足"
		"counterparty_declined": return "对方拒绝"
		"unsupported_clause_wish_only": return "该条款目前只能表达意愿"
		"no_active_plan": return "没有可确认的方案"
		"plan_id_mismatch": return "方案已更换"
		"cell_occupied_after_preview": return "预览后地块已被占用"
		"insufficient_resources_after_preview": return "预览后材料不足"
		"session_changed": return "本局会话已变化"
		"duplicate_plan": return "该方案已经确认过"
		_: return key


static func _condition_text(conditions: Variant) -> String:
	if not (conditions is Array):
		return "无"
	var labels: Array[String] = []
	for v in conditions as Array:
		var key: String = str(v)
		var label: String = ""
		match key:
			"financing_revoked": label = "融资被撤销"
			"not_met": label = "尚未结识该聚落"
			"shortage_of_daily_goods": label = "日常货物不足"
			"session_switched_or_cancelled": label = "本局会话已变化"
			_:
				if key.begins_with("target_cell_occupied"):
					label = "目标地块被占用"
				elif key.begins_with("cash_plus_financing_below"):
					label = "现金不足且融资未到位"
				elif key.begins_with("relation_below_"):
					label = "关系不足"
				else:
					label = "其他条件变化"
		if not labels.has(label):
			labels.append(label)
	return "、".join(labels) if not labels.is_empty() else "无"


static func _constraint_text(blocked: Variant) -> String:
	if not (blocked is Array) or (blocked as Array).is_empty():
		return "无"
	var labels: Array[String] = []
	for v in blocked as Array:
		var key: String = str(v)
		var label: String = "其他约束"
		if key.begins_with("region:"):
			label = "区域受限"
		elif key == "near_river":
			label = "无法临河"
		elif key == "preserve_forest":
			label = "无法保留森林"
		elif key.begins_with("available_cells"):
			label = "可用空地不足"
		elif key.begins_with("wood_shortage"):
			label = "木材不足"
		elif key.begins_with("stone_shortage"):
			label = "石料不足"
		if not labels.has(label):
			labels.append(label)
	return "、".join(labels)


static func _goods_text(goods: Variant) -> String:
	if not (goods is Dictionary):
		return "无"
	var parts: Array[String] = []
	for key in (goods as Dictionary).keys():
		parts.append("%s %d" % [IconsCatalog.get_resource_name(str(key)), int((goods as Dictionary)[key])])
	return "、".join(parts) if not parts.is_empty() else "无"


static func _clause_text(clause: String) -> String:
	match clause:
		"three_day_treaty": return "三日物资条约"
		"trade_rights_wish": return "贸易权（仅表达愿望）"
		_: return clause


static func _plant_text(plants: Array) -> String:
	var counts: Dictionary = {}
	for p_v in plants:
		if not (p_v is Dictionary):
			continue
		var p: Dictionary = p_v as Dictionary
		var key: String = str(p.get("resource_type", ""))
		counts[key] = int(counts.get(key, 0)) + 1
	var parts: Array[String] = []
	for key in counts.keys():
		parts.append("%s %d 处" % [IconsCatalog.get_resource_name(str(key)), int(counts[key])])
	return "、".join(parts) if not parts.is_empty() else "无"


static func _building_name(building_type: String) -> String:
	var def: Dictionary = BuildingsCatalog.BUILDINGS.get(building_type, {}) if BuildingsCatalog.BUILDINGS.get(building_type, {}) is Dictionary else {}
	return str(def.get("name", building_type))


static func _refresh_all(controller: Node) -> void:
	var st: Dictionary = _state(controller)
	if not _ui_ready(st):
		return
	_render_summary(controller)
	_render_business(controller)
	_render_diplomacy(controller)
	_render_story(controller)
	_render_build(controller)


static func _render_summary(controller: Node) -> void:
	var st: Dictionary = _state(controller)
	var ui: Dictionary = st.get("ui", {}) if st.get("ui") is Dictionary else {}
	var lbl: Label = ui.get("summary") as Label
	if lbl == null or not is_instance_valid(lbl):
		return
	var season: String = "?"
	var seasons: Array = TownCatalog.SEASONS
	if int(controller.season_index) >= 0 and int(controller.season_index) < seasons.size():
		season = str((seasons[int(controller.season_index)] as Dictionary).get("name", "?"))
	lbl.text = "第 %d 天 · %s · 金币 %d · 木材 %d · 石料 %d · 面包 %d · 蓝图 %d\n离线运行：不联网；只有你点“确认签署”或“确认建造”才会改变城镇。" % [
		int(controller.total_days_survived),
		season,
		int(controller.resources.get("gold", 0)),
		int(controller.resources.get("wood", 0)),
		int(controller.resources.get("stone", 0)),
		int(controller.resources.get("ration", 0)),
		int(controller.resources.get("blueprint", 0)),
	]


static func _render_business(controller: Node) -> void:
	var st: Dictionary = _state(controller)
	var ui: Dictionary = st.get("ui", {}) if st.get("ui") is Dictionary else {}
	var info: Label = ui.get("business_info") as Label
	var result: Label = ui.get("business_result") as Label
	if info == null or not is_instance_valid(info) or result == null or not is_instance_valid(result):
		return
	info.text = "现局：金币 %d · 面粉 %d · 面包 %d · 成交记录 %d 笔\n财报：本局暂无季度财报，因此不展示营收和利润。" % [
		int(controller.resources.get("gold", 0)),
		int(controller.resources.get("flour", 0)),
		int(controller.resources.get("ration", 0)),
		(controller.get("trade_records") as Array).size() if controller.get("trade_records") is Array else 0,
	]
	var r: Dictionary = st.get("business", {}) if st.get("business") is Dictionary else {}
	if r.is_empty():
		result.text = "尚未生成建议。"
		return
	var lines: Array[String] = []
	lines.append("企业号 %s · 开设分店 · 建议用地 %s" % [
		str(r.get("company_id", "GL01")),
		str(r.get("plot_cell", "（无）")),
	])
	lines.append("建店报价：金币 %d · 木材 %d · 石料 %d（面包房实际成本）" % [
		int(r.get("plot_cost_gold", 0)),
		int((r.get("plot_cost_full", {}) as Dictionary).get("wood", 0)),
		int((r.get("plot_cost_full", {}) as Dictionary).get("stone", 0)),
	])
	if not bool(r.get("technology_unlocked", true)):
		lines.append("提示：面包房科技尚未解锁，建议先研究对应科技。")
	var shortage: Array = r.get("material_shortage", []) if r.get("material_shortage") is Array else []
	if not shortage.is_empty():
		lines.append("材料缺口：%s" % "；".join(shortage))
	lines.append("依据：本局金币、面粉、面包、成交记录与空闲地块。")
	lines.append("建议失效：%s。" % _condition_text(r.get("invalidation_conditions", [])))
	if bool(r.get("ok", false)):
		lines.append("草案：%s" % _reason_text(r.get("reason", "")))
	else:
		lines.append("不能建议：%s" % _reason_text(r.get("reason", r.get("invalidation_reason", ""))))
	lines.append(str(r.get("financing_status", "")))
	lines.append("状态：仅建议，未建造、未付款。")
	result.text = "\n".join(lines)


static func _render_diplomacy(controller: Node) -> void:
	var st: Dictionary = _state(controller)
	var ui: Dictionary = st.get("ui", {}) if st.get("ui") is Dictionary else {}
	var faction_opt: OptionButton = ui.get("diplo_faction") as OptionButton
	var info: Label = ui.get("diplo_info") as Label
	var result: Label = ui.get("diplo_result") as Label
	if faction_opt == null or not is_instance_valid(faction_opt) or info == null or not is_instance_valid(info) or result == null or not is_instance_valid(result):
		return
	_refresh_faction_options(controller, faction_opt)

	var active: Dictionary = controller.diplomacy_state.get("active_treaty", {}) if controller.diplomacy_state.get("active_treaty") is Dictionary else {}
	var info_lines: Array[String] = []
	if active.is_empty():
		info_lines.append("当前无生效协议。")
	else:
		var afid: String = str(active.get("faction_id", ""))
		var aname: String = str((Diplomacy.FACTIONS.get(afid, {}) as Dictionary).get("short_name", afid))
		info_lines.append("生效协议：%s · 第 %d~%d 天 · 已交割 %d/%d 次" % [
			aname,
			int(active.get("start_day", 0)),
			int(active.get("end_day", 0)),
			int(active.get("total_runs", 0)),
			int(Diplomacy.TREATY_DURATION_DAYS),
		])
	var shortfall: String = Diplomacy.get_next_delivery_shortfall_text(
		controller.diplomacy_state, controller.resources, int(controller.resource_cap)
	)
	if not active.is_empty() and not shortfall.is_empty():
		info_lines.append(shortfall)
	info_lines.append("已结识 %d 个聚落；关系达到 %d 才可签订三日条约。" % [controller.get_diplomacy_met_factions().size(), int(Diplomacy.TREATY_MIN_REL)])
	info.text = "\n".join(info_lines)

	var draft: Dictionary = st.get("diplo_draft", {}) if st.get("diplo_draft") is Dictionary else {}
	var lines: Array[String] = []
	if draft.is_empty():
		lines.append(str(st.get("last_message", "")) if not str(st.get("last_message", "")).is_empty() else "尚未起草。")
	else:
		lines.append("草案 · 第 %d 天" % int(draft.get("requested_day", 0)))
		lines.append("条款：%s · 期限 %d 天 · 对方同意：%s" % [
			_clause_text(str(draft.get("clause_type", ""))),
			int(draft.get("duration_days", 0)),
			"是" if bool(draft.get("counterparty_agreed", false)) else "否",
		])
		var goods: Dictionary = draft.get("goods", {}) if draft.get("goods") is Dictionary else {}
		if bool(draft.get("executable", false)):
			lines.append("每日交付：%s；换取：%s" % [
				_goods_text(goods.get("give", {})),
				_goods_text(goods.get("take", {})),
			])
		lines.append("失效条件：%s" % _condition_text(draft.get("invalidation_conditions", [])))
		if not str(draft.get("reason", "")).is_empty():
			lines.append("未通过原因：%s" % _reason_text(draft.get("reason", "")))
		if bool(draft.get("counterparty_agreed", false)) and bool(draft.get("executable", false)):
			lines.append("【条约草案】期限 %d 天；每日交付 %s，换取 %s。待玩家确认生效。" % [
				int(draft.get("duration_days", 0)),
				_goods_text(goods.get("give", {})),
				_goods_text(goods.get("take", {})),
			])
		elif not str(draft.get("final_text", "")).is_empty():
			lines.append(str(draft.get("final_text", "")))
		else:
			lines.append("当前无法形成最终文本；物资不足或关系不足时不会扣款。")
	result.text = "\n".join(lines)
	_sync_diplomacy_controls(controller)


static func _render_story(controller: Node) -> void:
	var st: Dictionary = _state(controller)
	var ui: Dictionary = st.get("ui", {}) if st.get("ui") is Dictionary else {}
	var info: Label = ui.get("story_info") as Label
	var result: Label = ui.get("story_result") as Label
	if info == null or not is_instance_valid(info) or result == null or not is_instance_valid(result):
		return
	var season: String = "?"
	var seasons: Array = TownCatalog.SEASONS
	if int(controller.season_index) >= 0 and int(controller.season_index) < seasons.size():
		season = str((seasons[int(controller.season_index)] as Dictionary).get("name", "?"))
	var in_town: int = 0
	for v in controller.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and v.state != v.State.ON_EXPEDITION:
			in_town += 1
	var nearby_plants: int = 0
	for rid in controller.resource_nodes.keys():
		var rn: Dictionary = controller.resource_nodes[rid]
		if not PLANT_TYPES.has(str(rn.get("type", ""))):
			continue
		if int(rn.get("amount", 0)) <= 0:
			continue
		var cell: Vector2i = rn.get("cell", Vector2i.ZERO)
		var center: Vector2i = controller._world_to_cell(controller.get_town_center_pos())
		if absi(cell.x - center.x) + absi(cell.y - center.y) <= PLANT_SCAN_RADIUS:
			nearby_plants += 1
	info.text = "现局：%s · 在镇居民 %d · 附近可采植物 %d 处 · 蓝图 %d 份 · 剧情冷却 %d 天" % [
		season,
		in_town,
		nearby_plants,
		int(controller.resources.get("blueprint", 0)),
		int(EventDirector.REGULAR_COOLDOWN_DAYS),
	]
	var r: Dictionary = st.get("story_result", {}) if st.get("story_result") is Dictionary else {}
	if r.is_empty():
		result.text = "尚未请求。没有合适候选时不会发布委托。"
		return
	var lines: Array[String] = []
	var reward: Dictionary = r.get("reward_pool", {}) if r.get("reward_pool") is Dictionary else {}
	lines.append("任务：学者采集 · 居民 #%d · 奖励：蓝图 %d 份" % [
		int(r.get("resident_id", 0)),
		int(reward.get("blueprint", 0)),
	])
	var reachable: Array = r.get("reachable_plants", []) if r.get("reachable_plants") is Array else []
	if not reachable.is_empty():
		lines.append("可达植物：%s" % _plant_text(reachable))
	lines.append("投递：%s" % ("已送入信箱" if bool(r.get("published", false)) else "未发布"))
	if not str(r.get("reason", "")).is_empty():
		lines.append("说明：%s" % str(r.get("reason", "")))
	var pending: Array = controller.event_state.get("pending", [])
	lines.append("当前信箱：%d/%d" % [pending.size(), int(controller.EVENT_PENDING_CAP)])
	result.text = "\n".join(lines)


static func _render_build(controller: Node) -> void:
	var st: Dictionary = _state(controller)
	var ui: Dictionary = st.get("ui", {}) if st.get("ui") is Dictionary else {}
	var result_lbl: Label = ui.get("build_result") as Label
	if result_lbl == null or not is_instance_valid(result_lbl):
		return
	var plan: Dictionary = st.get("build_result", {}) if st.get("build_result") is Dictionary else {}
	var lines: Array[String] = []
	lines.append("现局：木材 %d · 石料 %d · 金币 %d · 已占用地块 %d" % [
		int(controller.resources.get("wood", 0)),
		int(controller.resources.get("stone", 0)),
		int(controller.resources.get("gold", 0)),
		controller.occupancy.size(),
	])
	if plan.is_empty():
		lines.append("尚未预览。确认前不占地、不扣料。")
	else:
		lines.append("方案：%s" % (
			"可确认" if bool(plan.get("ok", false)) and not bool(plan.get("invalidated", false)) else "不可确认"
		))
		var duration: String = str(plan.get("estimated_duration", ""))
		if duration.contains("字段"):
			duration = "即时落成"
		lines.append("建筑 %s · 需 %d 栋 · 容量 +%d · 木材 %d / 石料 %d · 工期 %s" % [
			_building_name(str(plan.get("building_type", ""))),
			int(plan.get("required_buildings", 0)),
			int(plan.get("capacity_gain", 0)),
			int(plan.get("cost_wood", 0)),
			int(plan.get("cost_stone", 0)),
			duration,
		])
		var cells: Array = plan.get("planned_cells", []) if plan.get("planned_cells") is Array else []
		lines.append("落位：%d 格" % cells.size())
		lines.append("保留森林 %d 格 · 冲突 %d 条 · 未满足：%s" % [
			int(plan.get("forest_preserved_count", 0)),
			(plan.get("conflicts", []) as Array).size() if plan.get("conflicts") is Array else 0,
			_constraint_text(plan.get("blocked_constraints", [])),
		])
		lines.append(str(plan.get("explanation", "")))
		var input: LineEdit = ui.get("build_input") as LineEdit
		if input != null and is_instance_valid(input):
			var current_prompt: String = input.text.strip_edges()
			if not str(st.get("build_prompt", "")).is_empty() and current_prompt != str(st.get("build_prompt", "")):
				lines.append("提示词已修改；旧方案不能确认，请重新预览。")
	if not str(st.get("last_message", "")).is_empty():
		lines.append(str(st.get("last_message", "")))
	result_lbl.text = "\n".join(lines)
	_sync_build_controls(controller)


static func _sync_diplomacy_controls(controller: Node) -> void:
	var st: Dictionary = _state(controller)
	var ui: Dictionary = st.get("ui", {}) if st.get("ui") is Dictionary else {}
	var faction_opt: OptionButton = ui.get("diplo_faction") as OptionButton
	var draft_btn: Button = ui.get("diplo_draft_btn") as Button
	var confirm_btn: Button = ui.get("diplo_confirm_btn") as Button
	if faction_opt == null or not is_instance_valid(faction_opt):
		return
	if draft_btn != null and is_instance_valid(draft_btn):
		draft_btn.disabled = _selected_option_meta(faction_opt).is_empty()
	if confirm_btn == null or not is_instance_valid(confirm_btn):
		return
	var draft: Dictionary = st.get("diplo_draft", {}) if st.get("diplo_draft") is Dictionary else {}
	var can_confirm: bool = not draft.is_empty() \
		and bool(draft.get("executable", false)) \
		and bool(draft.get("counterparty_agreed", false)) \
		and bool(draft.get("ok", false)) \
		and not str(st.get("diplo_request_id", "")).is_empty()
	confirm_btn.disabled = not can_confirm


static func _sync_build_controls(controller: Node) -> void:
	var st: Dictionary = _state(controller)
	var ui: Dictionary = st.get("ui", {}) if st.get("ui") is Dictionary else {}
	var confirm_btn: Button = ui.get("build_confirm_btn") as Button
	if confirm_btn == null or not is_instance_valid(confirm_btn):
		return
	var plan: Dictionary = st.get("build_result", {}) if st.get("build_result") is Dictionary else {}
	var input: LineEdit = ui.get("build_input") as LineEdit
	var same_prompt: bool = true
	if input != null and is_instance_valid(input):
		same_prompt = input.text.strip_edges() == str(st.get("build_prompt", ""))
	var can_confirm: bool = bool(plan.get("ok", false)) \
		and not bool(plan.get("invalidated", false)) \
		and not str(st.get("build_plan_id", "")).is_empty() \
		and same_prompt
	confirm_btn.disabled = not can_confirm


static func _refresh_faction_options(controller: Node, option: OptionButton) -> void:
	var current_id: String = _selected_option_meta(option)
	var met: Array[Dictionary] = controller.get_diplomacy_met_factions()
	option.clear()
	if met.is_empty():
		option.add_item("（尚未结识任何聚落）")
		option.set_item_metadata(0, "")
		option.set_item_disabled(0, true)
		option.select(0)
		return
	var selected_idx: int = 0
	for i in range(met.size()):
		var f: Dictionary = met[i]
		var label: String = "%s · 关系 %d" % [str(f.get("short_name", f.get("id", ""))), int(f.get("relation", 0))]
		option.add_item(label)
		option.set_item_metadata(i, str(f.get("id", "")))
		if str(f.get("id", "")) == current_id:
			selected_idx = i
	option.select(selected_idx)


static func _selected_option_meta(option: OptionButton) -> String:
	if option == null or not is_instance_valid(option) or option.item_count <= 0 or option.selected < 0:
		return ""
	return str(option.get_item_metadata(option.selected))


# ============================================================================
# Live-data helpers.
# ============================================================================

static func _find_vacant_plot(controller: Node) -> Vector2i:
	var center: Vector2i = controller._world_to_cell(controller.get_town_center_pos())
	for radius in range(1, 10):
		var ring: Array[Vector2i] = []
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				ring.append(center + Vector2i(dx, dy))
		ring.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			if a.y != b.y:
				return a.y < b.y
			return a.x < b.x
		)
		for cell in ring:
			if _is_vacant_cell(controller, cell):
				return cell
	return EMPTY_CELL


static func _is_vacant_cell(controller: Node, cell: Vector2i) -> bool:
	if not bool(controller.is_cell_unlocked(cell)):
		return false
	if int(controller.get_terrain_at(cell)) == 1:
		return false
	if controller.occupancy.has(cell) or controller.landmark_cell_index.has(cell):
		return false
	if not str(controller.surface_at(cell)).is_empty():
		return false
	return true


static func _collect_plant_catalog(controller: Node, center: Vector2i) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for rid_v in controller.resource_nodes.keys():
		var rid: int = int(rid_v)
		var rn_v: Variant = controller.resource_nodes[rid]
		if not (rn_v is Dictionary):
			continue
		var rn: Dictionary = rn_v as Dictionary
		var rtype: String = str(rn.get("type", ""))
		if not PLANT_TYPES.has(rtype):
			continue
		if int(rn.get("amount", 0)) <= 0:
			continue
		var cell: Vector2i = rn.get("cell", Vector2i.ZERO)
		var dist: int = absi(cell.x - center.x) + absi(cell.y - center.y)
		if dist > PLANT_SCAN_RADIUS:
			continue
		rows.append({
			"id": "plant_%d" % rid,
			"cell": cell,
			"present": true,
			"resource_type": rtype,
			"distance": dist,
		})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da: int = int(a.get("distance", 0))
		var db: int = int(b.get("distance", 0))
		if da != db:
			return da < db
		return str(a.get("id", "")) < str(b.get("id", ""))
	)
	if rows.size() > PLANT_CATALOG_LIMIT:
		rows.resize(PLANT_CATALOG_LIMIT)
	return rows


static func _first_in_town_villager(controller: Node) -> Node2D:
	for v in controller.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion():
			continue
		if bool(v.is_dead):
			continue
		if v.state == v.State.ON_EXPEDITION:
			continue
		return v
	return null


# ============================================================================
# State helpers.
# ============================================================================

static func _state(controller: Node) -> Dictionary:
	var key: int = controller.get_instance_id()
	var existing_v: Variant = _states.get(key)
	if existing_v is Dictionary:
		var existing: Dictionary = existing_v as Dictionary
		var wr_v: Variant = existing.get("controller_ref")
		if wr_v is WeakRef and (wr_v as WeakRef).get_ref() == controller:
			return existing
	var fresh: Dictionary = {
		"controller_ref": weakref(controller),
		"container_ref": null,
		"ui": {},
		"business": {},
		"diplo_draft": {},
		"diplo_request_id": "",
		"diplo_settled": {},
		"diplo_seq": 0,
		"story_result": {},
		"story_source_key": "",
		"build_result": {},
		"build_plan_id": "",
		"build_prompt": "",
		"build_settled": {},
		"last_message": "",
	}
	_states[key] = fresh
	controller.tree_exiting.connect(
		Callable(TownAdvisor, "_clear_state").bind(key), CONNECT_ONE_SHOT
	)
	return fresh


static func _clear_state(instance_id: int) -> void:
	_states.erase(instance_id)


static func _ui_ready(st: Dictionary) -> bool:
	var ui_v: Variant = st.get("ui", {})
	if not (ui_v is Dictionary):
		return false
	var ui: Dictionary = ui_v as Dictionary
	var root_v: Variant = ui.get("root")
	return root_v != null and is_instance_valid(root_v)


static func _clear_owned_children(container: VBoxContainer) -> void:
	for i in range(container.get_child_count() - 1, -1, -1):
		var child: Node = container.get_child(i)
		if bool(child.get_meta("_town_advisor_owned", false)):
			container.remove_child(child)
			child.queue_free()
