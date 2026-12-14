## Godot 4.5+ · res://tests/test_ai_news_e2e.tscn
## Frontier Morning Post, resident biographies, and town chronicle built from verified public events.
## Separates game-filled facts from labeled commentary, omits missing profit figures, and caches by issue_no.
extends RefCounted

const ReflectionTask = preload("res://intelligence/tasks/reflection.gd")

const ARCHIVE_ISSUES_CAP: int = 24
const ARCHIVE_BIO_CAP: int = 24
const ARCHIVE_CHRONICLE_CAP: int = 12


static func make_default_state() -> Dictionary:
	return {
		"issues": {},
		"issue_order": [],
		"biographies": {},
		"chronicles": [],
	}


static func sanitize_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = make_default_state()
	var issues_in: Variant = raw.get("issues", {})
	var order_in: Variant = raw.get("issue_order", [])
	if issues_in is Dictionary:
		var clean_issues: Dictionary = {}
		var clean_order: Array[String] = []
		var keys: Array = order_in as Array if (order_in is Array and not (order_in as Array).is_empty()) else (issues_in as Dictionary).keys()
		for k_v in keys:
			var k: String = str(k_v)
			if (issues_in as Dictionary).has(k) and (issues_in as Dictionary)[k] is Dictionary:
				clean_issues[k] = ((issues_in as Dictionary)[k] as Dictionary).duplicate(true)
				clean_order.append(k)
		while clean_order.size() > ARCHIVE_ISSUES_CAP:
			var old_k: String = clean_order.pop_front()
			clean_issues.erase(old_k)
		out["issues"] = clean_issues
		out["issue_order"] = clean_order
	if raw.get("biographies") is Dictionary:
		var bios: Dictionary = {}
		var bdict: Dictionary = raw["biographies"] as Dictionary
		var bkeys: Array = bdict.keys()
		bkeys.sort()
		for bk in bkeys:
			if bios.size() >= ARCHIVE_BIO_CAP:
				break
			if bdict[bk] is Dictionary:
				bios[str(bk)] = (bdict[bk] as Dictionary).duplicate(true)
		out["biographies"] = bios
	if raw.get("chronicles") is Array:
		var chrs: Array = []
		for ch_v in raw["chronicles"] as Array:
			if ch_v is Dictionary:
				chrs.append((ch_v as Dictionary).duplicate(true))
		while chrs.size() > ARCHIVE_CHRONICLE_CAP:
			chrs.pop_front()
		out["chronicles"] = chrs
	return out


## Publishes issue_no once from verified public facts & ledger figures; subsequent opens return archived text.
static func publish_or_get_issue(
	press_state: Dictionary,
	issue_no: int,
	world_facts: Dictionary,
	commentary_fn: Callable = Callable()
) -> Dictionary:
	if issue_no <= 0:
		return {"ok": false, "reason": "invalid_issue_no"}
	if not (press_state.get("issues") is Dictionary):
		press_state["issues"] = {}
	if not (press_state.get("issue_order") is Array):
		press_state["issue_order"] = []

	var ikey: String = str(issue_no)
	var issues: Dictionary = press_state["issues"]
	if issues.has(ikey):
		var cached_issue: Dictionary = (issues[ikey] as Dictionary).duplicate(true)
		cached_issue["reused_archive"] = true
		cached_issue["ok"] = true
		return cached_issue

	var day_num: int = int(world_facts.get("day", issue_no))
	var season_name: String = str(world_facts.get("season_name", "春季"))
	var town_name: String = str(world_facts.get("town_name", "无尽边境镇"))

	# Select ONLY public event IDs
	var public_sources: Array[String] = []
	var public_lines: Array[String] = []
	var raw_events: Variant = world_facts.get("events", [])
	if raw_events is Array:
		for ev_v in raw_events as Array:
			if not (ev_v is Dictionary):
				continue
			var ev: Dictionary = ev_v as Dictionary
			if str(ev.get("audience", "private")) != "public":
				continue
			var sid: String = str(ev.get("source_id", ""))
			if not sid.is_empty():
				public_sources.append(sid)
			public_lines.append("%s（来源:%s）" % [str(ev.get("summary", "")), sid])

	# Game-filled exact yield & revenue comparison (both relative % and raw values)
	var market_metrics: Dictionary = world_facts.get("market_metrics", {}) if world_facts.get("market_metrics") is Dictionary else {}
	var yield_line: String = ""
	if market_metrics.has("prev_yield") and market_metrics.has("cur_yield"):
		var py: float = float(market_metrics["prev_yield"])
		var cy: float = float(market_metrics["cur_yield"])
		var prev_rev: float = float(market_metrics.get("prev_revenue", 0.0))
		var cur_rev: float = float(market_metrics.get("cur_revenue", 0.0))
		var y_pct: float = ((cy - py) / maxf(1.0, py)) * 100.0
		var r_pct: float = ((cur_rev - prev_rev) / maxf(1.0, prev_rev)) * 100.0
		yield_line = "%s：产量 %.0f→%.0f（%+.1f%%），总收入 %.0f→%.0f 金币（%+.1f%%，谷贱伤农对照）" % [
			str(market_metrics.get("item_name", "粮食")),
			py,
			cy,
			y_pct,
			prev_rev,
			cur_rev,
			r_pct,
		]
		for tx_v in market_metrics.get("source_tx_ids", []):
			public_sources.append(str(tx_v))

	# Missing financial report -> MUST NOT publish profit figure!
	var profit_published: bool = false
	var fin_line: String = "【财报提示】本期尚未收到正式财报，暂不刊登利润数字。"
	if bool(world_facts.get("financial_report_available", false)) and world_facts.get("financial_report") is Dictionary:
		var fin: Dictionary = world_facts["financial_report"] as Dictionary
		if fin.has("net_profit"):
			profit_published = true
			fin_line = "【正式财报】本期净利润 %d 金币（营收 %d 金币）。" % [int(fin["net_profit"]), int(fin.get("revenue", 0))]

	var facts_lines: Array[String] = [
		"第 %d 期 · 第 %d 天（%s）· %s" % [issue_no, day_num, season_name, town_name],
	]
	if not yield_line.is_empty():
		facts_lines.append(yield_line)
	facts_lines.append(fin_line)
	for pl in public_lines:
		facts_lines.append("• " + pl)

	var facts_column: String = "\n".join(facts_lines)

	var raw_comment: String = ""
	if commentary_fn.is_valid():
		raw_comment = str(commentary_fn.call({"issue_no": issue_no, "facts": facts_column})).strip_edges()
	if raw_comment.is_empty():
		raw_comment = "谷物丰收压低单价，农场增产未必增收；请读者结合成本与公开账本再作判断。"
	var commentary_column: String = "[记者评论] " + raw_comment

	var issue_rec: Dictionary = {
		"ok": true,
		"issue_no": issue_no,
		"day": day_num,
		"season_name": season_name,
		"facts_column": facts_column,
		"commentary_column": commentary_column,
		"profit_published": profit_published,
		"sources": public_sources,
		"reused_archive": false,
	}

	var order_arr: Array = press_state["issue_order"]
	issues[ikey] = issue_rec.duplicate(true)
	order_arr.append(ikey)
	while order_arr.size() > ARCHIVE_ISSUES_CAP:
		var evicted: String = str(order_arr.pop_front())
		issues.erase(evicted)
	press_state["issues"] = issues
	press_state["issue_order"] = order_arr
	return issue_rec


## Compiles a resident biography strictly from that resident's verified experiences and adopted goals.
static func compile_biography(
	press_state: Dictionary,
	resident_id: int,
	resident_name: String,
	memory_state: Dictionary,
	family_state: Dictionary,
	bio_fn: Callable = Callable()
) -> Dictionary:
	if resident_id <= 0:
		return {"ok": false, "reason": "invalid_resident_id"}
	var prof: Dictionary = ReflectionTask.query_combined_profile(memory_state, family_state, resident_id)
	var timeline: Array[Dictionary] = []
	var sources: Array[String] = []
	for imp in prof.get("important_memories", []):
		if imp is Dictionary:
			timeline.append({
				"day": int((imp as Dictionary).get("day", 1)),
				"summary": str((imp as Dictionary).get("narrative", (imp as Dictionary).get("summary", ""))),
				"source_id": str((imp as Dictionary).get("source_id", "")),
			})
			sources.append(str((imp as Dictionary).get("source_id", "")))
	for gl in prof.get("adopted_goals", []):
		if gl is Dictionary:
			timeline.append({
				"day": int((gl as Dictionary).get("day", 1)),
				"summary": "立志目标：%s" % str((gl as Dictionary).get("title", "")),
				"source_id": str((gl as Dictionary).get("source_event_id", "")),
			})
	var text_lines: Array[String] = ["%s（居民 #%d）人物小传：" % [resident_name, resident_id]]
	for t_row in timeline:
		text_lines.append("• 第%d天：%s" % [int(t_row["day"]), str(t_row["summary"])])
	if timeline.is_empty():
		text_lines.append("• 踏实劳作，静待新篇。")
	var bio_text: String = "\n".join(text_lines)
	if bio_fn.is_valid():
		var custom_txt: String = str(bio_fn.call({"resident_id": resident_id, "timeline": timeline})).strip_edges()
		if not custom_txt.is_empty():
			bio_text = custom_txt

	if not (press_state.get("biographies") is Dictionary):
		press_state["biographies"] = {}
	var rec: Dictionary = {
		"ok": true,
		"resident_id": resident_id,
		"name": resident_name,
		"timeline": timeline,
		"sources": sources,
		"text": bio_text,
	}
	(press_state["biographies"] as Dictionary)[str(resident_id)] = rec.duplicate(true)
	return rec


## Builds a town chronicle volume strictly reusing already published issues and history ledger entries.
static func compile_town_chronicle(press_state: Dictionary, history_state: Dictionary, volume_title: String = "无尽边境镇志") -> Dictionary:
	var reused_nos: Array[int] = []
	var chapter_lines: Array[String] = ["《%s》" % volume_title]
	var issues: Dictionary = press_state.get("issues", {}) if press_state.get("issues") is Dictionary else {}
	var order_arr: Array = press_state.get("issue_order", []) if press_state.get("issue_order") is Array else []
	for ik_v in order_arr:
		var ik: String = str(ik_v)
		if issues.has(ik) and issues[ik] is Dictionary:
			var iss: Dictionary = issues[ik] as Dictionary
			reused_nos.append(int(iss.get("issue_no", 0)))
			chapter_lines.append("— 晨报第 %d 期摘录 —\n%s" % [int(iss.get("issue_no", 0)), str(iss.get("facts_column", ""))])
	for h_v in history_state.get("entries", []):
		if h_v is Dictionary:
			var h: Dictionary = h_v as Dictionary
			chapter_lines.append("— 编年第%d天：%s（%s）" % [int(h.get("day", 1)), str(h.get("summary", "")), str(h.get("source_key", ""))])

	var vol := {
		"ok": true,
		"title": volume_title,
		"reused_issue_nos": reused_nos,
		"text": "\n".join(chapter_lines),
	}
	if not (press_state.get("chronicles") is Array):
		press_state["chronicles"] = []
	var chrs: Array = press_state["chronicles"]
	chrs.append(vol.duplicate(true))
	while chrs.size() > ARCHIVE_CHRONICLE_CAP:
		chrs.pop_front()
	press_state["chronicles"] = chrs
	return vol


static func estimate_archive_bytes(press_state: Dictionary) -> int:
	return JSON.stringify(press_state).to_utf8_buffer().size()
