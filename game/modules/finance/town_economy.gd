## Godot 4.8+ · res://modules/finance/ledger_api.gd
## Runtime: Godot 4.8 GDScript (pure static town economy rules).
## Does: returns default/restored economy state, opens/refills/closes firms, settles daily wages, household bread purchases,
##       household emergency reserves and budget queries, and refunds.
## Does not: touch nodes, UI, storage, legacy scripts, resident training funds or external services.
## Reads only the state, snapshot and command dictionaries passed in; every call returns fresh data.
## Usage: TownEconomy.economy_default(), economy_restore(raw, day), economy_restore_checked(raw, day), household_budget(...);
##        economy_step(previous, snapshot, command) -> result envelope.
extends RefCounted

const BUSINESS_CAPITAL: int = 10
const DAILY_WAGE: int = 2
const MEAL_PRICE: int = 2
const REFILL_AMOUNT: int = BUSINESS_CAPITAL
const BREAD_SALE_TOWN: int = 1
const BREAD_SALE_BAKERY: int = 1
const RESERVE_VALUES: Array[int] = [0, 2, 4]
const MAX_EVENTS: int = 20
const MAX_AMOUNT: int = 9_000_000_000_000_000
const TOP_LEVEL_KEYS: Array[String] = ["last_day", "firms", "wallets", "events", "next_id"]
const FIRM_FIELDS: Array[String] = ["balance", "funded", "paid", "sales", "worker", "last_wage_day"]
const WALLET_FIELDS: Array[String] = ["balance", "earned", "spent", "reserve"]
const BUSINESS_JOBS: Array[String] = ["farm", "iron_mine", "bakery"]
const JOB_NAMES: Dictionary = {
	"farm": "农田",
	"iron_mine": "铁矿",
	"bakery": "面包房",
}


## Returns the fixed empty economy state used by fresh saves and rejected restores.
static func economy_default() -> Dictionary:
	var events: Array[String] = []
	return {
		"last_day": 0,
		"firms": {},
		"wallets": {},
		"events": events,
		"next_id": 1,
	}


## Validates raw saved state and returns a bare canonical state dict using economy_restore_checked.
## Never-active empty ledger stays identical to economy_default with last_day 0; active states pin last_day to day.
static func economy_restore(raw: Variant, day: int) -> Dictionary:
	var checked: Dictionary = economy_restore_checked(raw, day)
	return checked["state"]


## Validates raw saved state and returns {ok, reason, state}; malformed entries are dropped while valid records survive.
## Explicit {}, non-dictionaries, bad top-level fields and malformed firms/wallets/events set ok=false with a Chinese reason.
static func economy_restore_checked(raw: Variant, day: int) -> Dictionary:
	if day < 0 or day > MAX_AMOUNT:
		return {"ok": false, "reason": "日期参数异常", "state": economy_default()}
	if not (raw is Dictionary):
		return {"ok": false, "reason": "状态不是字典", "state": economy_default()}
	var raw_dict: Dictionary = raw as Dictionary
	if raw_dict.is_empty():
		return {"ok": false, "reason": "状态为空", "state": economy_default()}
	return _restored_state_checked(raw_dict, day)


## Returns household reserve budget for rid using the same same-house calculation as meal purchases.
static func household_budget(state: Dictionary, snapshot: Dictionary, rid: int) -> Dictionary:
	var empty_budget: Dictionary = {
		"reserve": 0,
		"house_reserve": 0,
		"house_balance": 0,
		"available": 0,
	}
	var parsed_state: Dictionary = _parse_previous(state)
	if parsed_state.is_empty():
		return empty_budget
	var snap: Dictionary = _parse_snapshot(snapshot, "reserve")
	if snap.is_empty():
		return empty_budget
	var people: Dictionary = snap["people"]
	var wallets: Dictionary = parsed_state["wallets"]
	var reserve: int = _wallet_reserve(wallets, rid)
	var person_v: Variant = people.get(rid, null)
	if not (person_v is Dictionary):
		empty_budget["reserve"] = reserve
		return empty_budget
	var person: Dictionary = person_v
	var house: String = str(person["house"])
	if bool(person["child"]) or house.is_empty():
		empty_budget["reserve"] = reserve
		return empty_budget
	var totals: Dictionary = _household_totals(wallets, people, house)
	return {
		"reserve": reserve,
		"house_reserve": int(totals["house_reserve"]),
		"house_balance": int(totals["house_balance"]),
		"available": int(totals["available"]),
	}


## Applies one open, refill, close, reserve or day command without mutating inputs and returns the unified result envelope.
static func economy_step(previous: Dictionary, snapshot: Dictionary, command: Dictionary) -> Dictionary:
	var state: Dictionary = _parse_previous(previous)
	if state.is_empty():
		return _result(false, "invalid_state", economy_default())
	var kind_v: Variant = command.get("kind", null)
	if not (kind_v is String):
		return _result(false, "invalid_command", state)
	var kind: String = str(kind_v)
	if kind != "open" and kind != "day" and kind != "refill" and kind != "close" and kind != "reserve":
		return _result(false, "invalid_command", state)
	var snap: Dictionary = _parse_snapshot(snapshot, kind)
	if snap.is_empty():
		return _result(false, "invalid_snapshot", state)
	if kind == "open":
		return _step_open(state, snap, command)
	if kind == "refill":
		return _step_refill(state, snap, command)
	if kind == "close":
		return _step_close(state, snap, command)
	if kind == "reserve":
		return _step_reserve(state, snap, command)
	return _step_day(state, snap)


## Creates a firm for a farm, iron mine or bakery site with fresh town capital; same-day wages stay blocked.
static func _step_open(state: Dictionary, snap: Dictionary, command: Dictionary) -> Dictionary:
	var key: String = _command_key(command)
	if key.is_empty():
		return _result(false, "invalid_key", state)
	var firms: Dictionary = state["firms"]
	if firms.has(key):
		return _result(false, "already_open", state)
	var sites: Dictionary = snap["sites"]
	if not sites.has(key):
		return _result(false, "no_site", state)
	var site: Dictionary = sites[key]
	var job: String = str(site["job"])
	if not BUSINESS_JOBS.has(job):
		return _result(false, "invalid_job", state)
	var worker: int = _eligible_worker(site, snap["people"])
	if worker <= 0:
		return _result(false, "no_worker", state)
	if int(snap["gold"]) < BUSINESS_CAPITAL:
		return _result(false, "insufficient_gold", state)
	var day: int = int(snap["day"])
	firms[key] = {
		"balance": BUSINESS_CAPITAL,
		"funded": BUSINESS_CAPITAL,
		"paid": 0,
		"sales": 0,
		"worker": worker,
		"last_wage_day": day,
	}
	_next_tx_id(state)
	_append_event(state, "第%d天 开办%s企业%s，镇库注资%d金（企业余额%d金）" % [
		day, _job_name(job), key, BUSINESS_CAPITAL, BUSINESS_CAPITAL,
	])
	return _result(true, "", state, -BUSINESS_CAPITAL)


## Adds another 10 town gold to an opened firm whose balance is below DAILY_WAGE and that has a qualified worker.
static func _step_refill(state: Dictionary, snap: Dictionary, command: Dictionary) -> Dictionary:
	var key: String = _command_key(command)
	if key.is_empty():
		return _result(false, "invalid_key", state)
	var firms: Dictionary = state["firms"]
	if not firms.has(key):
		return _result(false, "no_firm", state)
	var firm: Dictionary = firms[key]
	if int(firm["balance"]) >= DAILY_WAGE:
		return _result(false, "balance_sufficient", state)
	var sites: Dictionary = snap["sites"]
	if not sites.has(key):
		return _result(false, "no_worker", state)
	var site: Dictionary = sites[key]
	if not BUSINESS_JOBS.has(str(site["job"])):
		return _result(false, "no_worker", state)
	var worker: int = _eligible_worker(site, snap["people"])
	if worker <= 0:
		return _result(false, "no_worker", state)
	if int(snap["gold"]) < REFILL_AMOUNT:
		return _result(false, "insufficient_gold", state)
	var day: int = int(snap["day"])
	firm["balance"] = int(firm["balance"]) + REFILL_AMOUNT
	firm["funded"] = int(firm["funded"]) + REFILL_AMOUNT
	firm["worker"] = worker
	_next_tx_id(state)
	_append_event(state, "第%d天 企业%s补充注资%d金（余额%d金，累计注资%d金）" % [
		day, key, REFILL_AMOUNT, int(firm["balance"]), int(firm["funded"]),
	])
	return _result(true, "", state, -REFILL_AMOUNT)


## Closes one existing firm immediately, refunds its balance to the town and runs no daily settlement.
static func _step_close(state: Dictionary, snap: Dictionary, command: Dictionary) -> Dictionary:
	var key: String = _command_key(command)
	if key.is_empty():
		return _result(false, "invalid_key", state)
	var firms: Dictionary = state["firms"]
	if not firms.has(key):
		return _result(false, "no_firm", state)
	var refund: int = _close_firm(state, key, int(snap["day"]), "闭户")
	return _result(true, "", state, refund)


## Sets one main-town adult's personal emergency reserve without moving money, changing last_day or settling days.
static func _step_reserve(state: Dictionary, snap: Dictionary, command: Dictionary) -> Dictionary:
	var rid_v: Variant = _canonical_int(command.get("rid", null))
	if rid_v == null or int(rid_v) <= 0:
		return _result(false, "invalid_rid", state)
	var amount_v: Variant = _canonical_int(command.get("amount", null))
	if amount_v == null or not RESERVE_VALUES.has(int(amount_v)):
		return _result(false, "invalid_amount", state)
	var rid: int = int(rid_v)
	var amount: int = int(amount_v)
	var people: Dictionary = snap["people"]
	if not people.has(rid):
		return _result(false, "invalid_rid", state)
	var person: Dictionary = people[rid]
	if bool(person["child"]):
		return _result(false, "child", state)
	if str(person["house"]).is_empty():
		return _result(false, "subtown", state)
	var wallets: Dictionary = state["wallets"]
	var current: int = _wallet_reserve(wallets, rid)
	if current == amount:
		return _result(true, "", state)
	var key: String = str(rid)
	if wallets.has(key):
		var wallet: Dictionary = wallets[key]
		wallet["reserve"] = amount
	else:
		wallets[key] = {"balance": 0, "earned": 0, "spent": 0, "reserve": amount}
	_append_event(state, "第%d天 居民#%d 家庭应急储蓄设为%d金" % [int(snap["day"]), rid, amount])
	return _result(true, "", state)


## Runs one day: removes vanished firms/wallets, pays wages in key order, then sells at most one bread per household.
static func _step_day(state: Dictionary, snap: Dictionary) -> Dictionary:
	var day: int = int(snap["day"])
	var firms: Dictionary = state["firms"]
	var wallets: Dictionary = state["wallets"]
	if firms.is_empty() and wallets.is_empty():
		return _result(true, "", state)
	if day <= int(state["last_day"]):
		return _result(false, "already_settled", state)
	var sites: Dictionary = snap["sites"]
	var people: Dictionary = snap["people"]
	var gold_delta: int = 0
	var ration_delta: int = 0
	var meals: Dictionary = {}

	var firm_keys: Array = firms.keys()
	firm_keys.sort()
	for key_v in firm_keys:
		var key: String = str(key_v)
		if not sites.has(key):
			gold_delta += _close_firm(state, key, day, "消失")

	var wallet_keys: Array = wallets.keys()
	wallet_keys.sort()
	for wallet_key_v in wallet_keys:
		var wallet_key: String = str(wallet_key_v)
		var rid: int = int(wallet_key)
		if people.has(rid):
			continue
		var wallet: Dictionary = wallets[wallet_key]
		var refund: int = int(wallet["balance"])
		wallets.erase(wallet_key)
		if refund > 0:
			gold_delta += refund
			_next_tx_id(state)
			_append_event(state, "第%d天 居民#%s失去镇籍，余款%d金退回镇库" % [day, wallet_key, refund])

	var paid_rids: Dictionary = {}
	var wage_keys: Array = firms.keys()
	wage_keys.sort()
	for key_v in wage_keys:
		var key: String = str(key_v)
		var firm: Dictionary = firms[key]
		var site: Dictionary = sites[key]
		var worker: int = _eligible_worker(site, people)
		firm["worker"] = worker
		if worker <= 0:
			continue
		if int(firm["last_wage_day"]) >= day:
			continue
		if paid_rids.has(worker):
			continue
		var label: String = _firm_label(key, site)
		if int(firm["balance"]) < DAILY_WAGE:
			_append_event(state, "第%d天 企业%s工资%d金未发：余额不足（余%d金）" % [
				day, label, DAILY_WAGE, int(firm["balance"]),
			])
			continue
		firm["balance"] = int(firm["balance"]) - DAILY_WAGE
		firm["paid"] = int(firm["paid"]) + DAILY_WAGE
		firm["last_wage_day"] = day
		var wallet: Dictionary = _ensure_wallet(state, worker)
		wallet["balance"] = int(wallet["balance"]) + DAILY_WAGE
		wallet["earned"] = int(wallet["earned"]) + DAILY_WAGE
		paid_rids[worker] = true
		_next_tx_id(state)
		_append_event(state, "第%d天 企业%s发工资%d金给#%d（余额%d金）" % [
			day, label, DAILY_WAGE, worker, int(firm["balance"]),
		])

	var bakery_key: String = _first_bakery_key(state, sites)
	if not bakery_key.is_empty():
		var ration_left: int = int(snap["ration"])
		var houses: Dictionary = _group_households(people)
		var house_keys: Array = houses.keys()
		house_keys.sort()
		for house_v in house_keys:
			if ration_left <= 0:
				break
			var members: Array = houses[house_v]
			members.sort()
			var totals: Dictionary = _household_totals(wallets, people, str(house_v))
			if int(totals["available"]) < MEAL_PRICE:
				continue
			var payer_rid: int = 0
			for rid_v in members:
				var member_rid: int = int(rid_v)
				var wallet_key: String = str(member_rid)
				if not wallets.has(wallet_key):
					continue
				if int((wallets[wallet_key] as Dictionary)["balance"]) >= MEAL_PRICE:
					payer_rid = member_rid
					break
			if payer_rid <= 0:
				continue
			var payer_key: String = str(payer_rid)
			var payer: Dictionary = wallets[payer_key]
			payer["balance"] = int(payer["balance"]) - MEAL_PRICE
			payer["spent"] = int(payer["spent"]) + MEAL_PRICE
			var bakery: Dictionary = firms[bakery_key]
			bakery["balance"] = int(bakery["balance"]) + BREAD_SALE_BAKERY
			bakery["sales"] = int(bakery["sales"]) + BREAD_SALE_BAKERY
			ration_left -= 1
			ration_delta -= 1
			gold_delta += BREAD_SALE_TOWN
			meals[payer_key] = 1
			_next_tx_id(state)
			_append_event(state, "第%d天 家庭%s买面包1个，付%d金（#%d付，面包房收%d金，镇库收%d金）" % [
				day, str(house_v), MEAL_PRICE, payer_rid, BREAD_SALE_BAKERY, BREAD_SALE_TOWN,
			])

	state["last_day"] = day
	return _result(true, "", state, gold_delta, ration_delta, meals)


## Removes one firm record, adds its balance refund to the caller and logs the dated amount.
static func _close_firm(state: Dictionary, key: String, day: int, action: String) -> int:
	var firms: Dictionary = state["firms"]
	var firm: Dictionary = firms[key]
	var refund: int = int(firm["balance"])
	firms.erase(key)
	_next_tx_id(state)
	_append_event(state, "第%d天 企业%s%s，余款%d金退回镇库" % [day, key, action, refund])
	return refund


## Returns the first existing bakery firm key in stable order, or "" when no bakery is operating.
static func _first_bakery_key(state: Dictionary, sites: Dictionary) -> String:
	var firms: Dictionary = state["firms"]
	var keys: Array = firms.keys()
	keys.sort()
	for key_v in keys:
		var key: String = str(key_v)
		if not sites.has(key):
			continue
		var site: Dictionary = sites[key]
		if str(site["job"]) == "bakery":
			return key
	return ""


## Groups town residents by non-empty house id; sub-town residents with empty house are left out.
static func _group_households(people: Dictionary) -> Dictionary:
	var houses: Dictionary = {}
	var rids: Array = people.keys()
	rids.sort()
	for rid_v in rids:
		var rid: int = int(rid_v)
		var person: Dictionary = people[rid_v]
		var house: String = str(person["house"])
		if house.is_empty():
			continue
		if not houses.has(house):
			houses[house] = []
		(houses[house] as Array).append(rid)
	return houses


## Returns one resident wallet reserve, treating missing wallets or missing fields as 0.
static func _wallet_reserve(wallets: Dictionary, rid: int) -> int:
	if rid <= 0:
		return 0
	var key: String = str(rid)
	if not wallets.has(key):
		return 0
	var wallet_v: Variant = wallets[key]
	if not (wallet_v is Dictionary):
		return 0
	return int((wallet_v as Dictionary).get("reserve", 0))


## Sums main-town same-household adult reserves and household wallet balances; available floors at 0.
static func _household_totals(wallets: Dictionary, people: Dictionary, house: String) -> Dictionary:
	if house.is_empty():
		return {"house_reserve": 0, "house_balance": 0, "available": 0}
	var house_reserve: int = 0
	var house_balance: int = 0
	var rids: Array = people.keys()
	rids.sort()
	for rid_v in rids:
		var rid: int = int(rid_v)
		var person: Dictionary = people[rid_v]
		if str(person["house"]) != house:
			continue
		var wallet_key: String = str(rid)
		if not wallets.has(wallet_key):
			continue
		var wallet: Dictionary = wallets[wallet_key]
		house_balance += int(wallet["balance"])
		if not bool(person["child"]):
			house_reserve += int(wallet.get("reserve", 0))
	return {
		"house_reserve": house_reserve,
		"house_balance": house_balance,
		"available": maxi(0, house_balance - house_reserve),
	}


## Returns the town adult rid on a site, or 0 when the site has no present local non-child adult.
static func _eligible_worker(site: Dictionary, people: Dictionary) -> int:
	var rid: int = int(site["rid"])
	if rid <= 0 or not people.has(rid):
		return 0
	var person: Dictionary = people[rid]
	if bool(person["child"]):
		return 0
	if str(person["house"]).is_empty():
		return 0
	return rid


## Returns or creates the wallet record for one resident id.
static func _ensure_wallet(state: Dictionary, rid: int) -> Dictionary:
	var wallets: Dictionary = state["wallets"]
	var key: String = str(rid)
	if not wallets.has(key):
		wallets[key] = {"balance": 0, "earned": 0, "spent": 0, "reserve": 0}
	return wallets[key]


## Returns the command's key when it is a non-empty String, otherwise "".
static func _command_key(command: Dictionary) -> String:
	var key_v: Variant = command.get("key", null)
	if not (key_v is String):
		return ""
	return str(key_v)


## Increments the transaction serial and returns the previous value.
static func _next_tx_id(state: Dictionary) -> int:
	var tx_id: int = int(state["next_id"])
	state["next_id"] = tx_id + 1
	return tx_id


## Appends one dated amount event and keeps only the newest MAX_EVENTS entries.
static func _append_event(state: Dictionary, text: String) -> void:
	var events: Array = state["events"]
	events.append(text)
	while events.size() > MAX_EVENTS:
		events.remove_at(0)
	state["events"] = events


## Returns the Chinese job name for event text.
static func _job_name(job: String) -> String:
	if JOB_NAMES.has(job):
		return str(JOB_NAMES[job])
	return job


## Builds a readable firm label from its site job and stable key.
static func _firm_label(key: String, site: Dictionary) -> String:
	return "%s(%s)" % [_job_name(str(site["job"])), key]


## Builds the unified result envelope and copies meals so callers never share the state dict.
static func _result(
	ok: bool,
	reason: String,
	state: Dictionary,
	gold_delta: int = 0,
	ration_delta: int = 0,
	meals: Dictionary = {}
) -> Dictionary:
	return {
		"ok": ok,
		"reason": reason,
		"state": state,
		"gold_delta": gold_delta,
		"ration_delta": ration_delta,
		"meals": meals.duplicate(true),
	}


## Converts an int or whole finite float within range to int; returns null for any other value.
static func _canonical_int(value: Variant) -> Variant:
	if typeof(value) == TYPE_INT:
		var number: int = int(value)
		if number < -MAX_AMOUNT or number > MAX_AMOUNT:
			return null
		return number
	if typeof(value) != TYPE_FLOAT:
		return null
	var f: float = float(value)
	if not is_finite(f):
		return null
	if f != floor(f) or f < -float(MAX_AMOUNT) or f > float(MAX_AMOUNT):
		return null
	return int(f)


## Returns true when a wallet key is the canonical decimal string of a positive resident id.
static func _is_rid_key(value: Variant) -> bool:
	if not (value is String):
		return false
	var text: String = str(value)
	if text.is_empty() or not text.is_valid_int():
		return false
	var rid: int = int(text)
	if rid <= 0:
		return false
	return str(rid) == text


## Validates raw fields with salvage: valid records survive, malformed ones are dropped and listed in a Chinese reason.
static func _restored_state_checked(raw: Dictionary, day: int) -> Dictionary:
	var issues: Array[String] = []
	for required in TOP_LEVEL_KEYS:
		if not raw.has(required):
			_add_issue(issues, "缺少必要字段")
	for key_v in raw.keys():
		if not (key_v is String) or not TOP_LEVEL_KEYS.has(str(key_v)):
			_add_issue(issues, "顶层字段异常")
	if raw.has("last_day"):
		var last_v: Variant = _canonical_int(raw["last_day"])
		if last_v == null or int(last_v) < 0 or int(last_v) > day:
			_add_issue(issues, "日期字段异常")
	var next_id: int = 1
	if raw.has("next_id"):
		var next_v: Variant = _canonical_int(raw["next_id"])
		if next_v == null or int(next_v) < 1:
			_add_issue(issues, "交易序号异常")
		else:
			next_id = int(next_v)
	var firms_out: Dictionary = {}
	if raw.has("firms"):
		if not (raw["firms"] is Dictionary):
			_add_issue(issues, "企业记录异常")
		else:
			var firms_raw: Dictionary = raw["firms"]
			for key_v in firms_raw.keys():
				if not (key_v is String) or str(key_v).is_empty():
					_add_issue(issues, "企业记录异常")
					continue
				var firm: Dictionary = _validate_firm_record(firms_raw[key_v], day)
				if firm.is_empty():
					_add_issue(issues, "企业记录异常")
					continue
				firms_out[str(key_v)] = firm
	var wallets_out: Dictionary = {}
	if raw.has("wallets"):
		if not (raw["wallets"] is Dictionary):
			_add_issue(issues, "工资钱包记录异常")
		else:
			var wallets_raw: Dictionary = raw["wallets"]
			for wallet_key_v in wallets_raw.keys():
				if not _is_rid_key(wallet_key_v):
					_add_issue(issues, "工资钱包记录异常")
					continue
				var wallet: Dictionary = _validate_wallet_record(wallets_raw[wallet_key_v])
				if wallet.is_empty():
					_add_issue(issues, "工资钱包记录异常")
					continue
				wallets_out[str(wallet_key_v)] = wallet
	var events_out: Array[String] = []
	if raw.has("events"):
		if not (raw["events"] is Array):
			_add_issue(issues, "事件记录异常")
		else:
			var events_raw: Array = raw["events"]
			for event_v in events_raw:
				if not (event_v is String):
					_add_issue(issues, "事件记录异常")
					continue
				var event_text: String = str(event_v)
				if not _is_event_record(event_text, day):
					_add_issue(issues, "事件记录异常")
					continue
				events_out.append(event_text)
			if events_out.size() > MAX_EVENTS:
				_add_issue(issues, "事件记录过多")
				while events_out.size() > MAX_EVENTS:
					events_out.remove_at(0)
	var is_empty_ledger: bool = firms_out.is_empty() and wallets_out.is_empty() and events_out.is_empty() and next_id == 1
	var state: Dictionary = {
		"last_day": 0 if is_empty_ledger else day,
		"firms": firms_out,
		"wallets": wallets_out,
		"events": events_out,
		"next_id": next_id,
	}
	if issues.is_empty():
		return {"ok": true, "reason": "", "state": state}
	return {"ok": false, "reason": _issues_reason(issues), "state": state}


## Appends one unique readable issue to the restore issue list.
static func _add_issue(issues: Array[String], reason: String) -> void:
	if not issues.has(reason):
		issues.append(reason)


## Joins issue reasons into one short Chinese string.
static func _issues_reason(issues: Array[String]) -> String:
	var reason: String = ""
	for issue in issues:
		if reason.is_empty():
			reason = issue
		else:
			reason += "；" + issue
	return reason


## Validates one firm record, including non-negative integers, dates and balance = funded + sales - paid.
## Older records missing funded derive funded = balance + paid - sales when that value is valid.
static func _validate_firm_record(record: Variant, day: int) -> Dictionary:
	if not (record is Dictionary):
		return {}
	var rec: Dictionary = record
	for key_v in rec.keys():
		if not (key_v is String) or not FIRM_FIELDS.has(str(key_v)):
			return {}
	for field in ["balance", "paid", "sales", "worker", "last_wage_day"]:
		if not rec.has(field):
			return {}
		var value: Variant = _canonical_int(rec[field])
		if value == null or int(value) < 0:
			return {}
	var balance: int = int(_canonical_int(rec["balance"]))
	var paid: int = int(_canonical_int(rec["paid"]))
	var sales: int = int(_canonical_int(rec["sales"]))
	var worker: int = int(_canonical_int(rec["worker"]))
	var last_wage_day: int = int(_canonical_int(rec["last_wage_day"]))
	if last_wage_day > day:
		return {}
	var funded: int = 0
	if rec.has("funded"):
		var funded_v: Variant = _canonical_int(rec["funded"])
		if funded_v == null or int(funded_v) < 0:
			return {}
		funded = int(funded_v)
	else:
		var derived: int = balance + paid - sales
		if derived < 0 or derived > MAX_AMOUNT:
			return {}
		funded = derived
	if balance != funded + sales - paid:
		return {}
	return {
		"balance": balance,
		"funded": funded,
		"paid": paid,
		"sales": sales,
		"worker": worker,
		"last_wage_day": last_wage_day,
	}


## Validates one wallet record, including non-negative integers, reserve in {0,2,4} and balance = earned - spent.
## Older wallets missing reserve default that field to 0.
static func _validate_wallet_record(record: Variant) -> Dictionary:
	if not (record is Dictionary):
		return {}
	var rec: Dictionary = record
	for key_v in rec.keys():
		if not (key_v is String) or not WALLET_FIELDS.has(str(key_v)):
			return {}
	for field in ["balance", "earned", "spent"]:
		if not rec.has(field):
			return {}
		var value: Variant = _canonical_int(rec[field])
		if value == null or int(value) < 0:
			return {}
	var reserve: int = 0
	if rec.has("reserve"):
		var reserve_v: Variant = _canonical_int(rec["reserve"])
		if reserve_v == null or not RESERVE_VALUES.has(int(reserve_v)):
			return {}
		reserve = int(reserve_v)
	var balance: int = int(_canonical_int(rec["balance"]))
	var earned: int = int(_canonical_int(rec["earned"]))
	var spent: int = int(_canonical_int(rec["spent"]))
	if balance != earned - spent:
		return {}
	return {
		"balance": balance,
		"earned": earned,
		"spent": spent,
		"reserve": reserve,
	}


## Checks that one event string is non-empty, has a valid date not after day, and carries a gold amount.
static func _is_event_record(text: String, day: int) -> bool:
	if text.is_empty():
		return false
	var date_re: RegEx = RegEx.create_from_string("第(\\d+)天")
	var date_matches: Array = date_re.search_all(text)
	if date_matches.is_empty():
		return false
	var remainder: String = text
	for match_v in date_matches:
		var m: RegExMatch = match_v
		var date_text: String = m.get_string(1)
		if not date_text.is_valid_int():
			return false
		var event_day: int = int(date_text)
		if event_day < 0 or event_day > day:
			return false
		remainder = remainder.replace(m.get_string(0), "")
	var amount_re: RegEx = RegEx.create_from_string("\\d")
	return amount_re.search(remainder) != null


## Copies a step's previous state into canonical fresh data; returns {} for invalid input.
## Derives funded only for older manual firm records that lack the field.
static func _parse_previous(previous: Dictionary) -> Dictionary:
	if previous.is_empty():
		return economy_default()
	var state: Dictionary = economy_default()
	if previous.has("last_day"):
		var last_v: Variant = _canonical_int(previous["last_day"])
		if last_v == null or int(last_v) < 0:
			return {}
		state["last_day"] = int(last_v)
	if previous.has("next_id"):
		var next_v: Variant = _canonical_int(previous["next_id"])
		if next_v == null or int(next_v) < 1:
			return {}
		state["next_id"] = int(next_v)
	if previous.has("firms"):
		if not (previous["firms"] is Dictionary):
			return {}
		var firms_raw: Dictionary = previous["firms"]
		var firms_out: Dictionary = {}
		for key_v in firms_raw.keys():
			if not (key_v is String) or str(key_v).is_empty():
				return {}
			var rec_v: Variant = firms_raw[key_v]
			if not (rec_v is Dictionary):
				return {}
			var rec: Dictionary = rec_v
			var balance_v: Variant = _canonical_int(rec.get("balance", 0))
			var paid_v: Variant = _canonical_int(rec.get("paid", 0))
			var sales_v: Variant = _canonical_int(rec.get("sales", 0))
			var worker_v: Variant = _canonical_int(rec.get("worker", 0))
			var last_v: Variant = _canonical_int(rec.get("last_wage_day", 0))
			if balance_v == null or paid_v == null or sales_v == null or worker_v == null or last_v == null:
				return {}
			var balance: int = int(balance_v)
			var paid: int = int(paid_v)
			var sales: int = int(sales_v)
			var worker: int = int(worker_v)
			var last_wage_day: int = int(last_v)
			if balance < 0 or paid < 0 or sales < 0 or worker < 0 or last_wage_day < 0:
				return {}
			var funded: int = 0
			if rec.has("funded"):
				var funded_v: Variant = _canonical_int(rec["funded"])
				if funded_v == null or int(funded_v) < 0:
					return {}
				funded = int(funded_v)
			else:
				funded = balance - sales + paid
				if funded < 0 or funded > MAX_AMOUNT:
					return {}
			if balance != funded + sales - paid:
				return {}
			firms_out[str(key_v)] = {
				"balance": balance,
				"funded": funded,
				"paid": paid,
				"sales": sales,
				"worker": worker,
				"last_wage_day": last_wage_day,
			}
		state["firms"] = firms_out
	if previous.has("wallets"):
		if not (previous["wallets"] is Dictionary):
			return {}
		var wallets_raw: Dictionary = previous["wallets"]
		var wallets_out: Dictionary = {}
		for wallet_key_v in wallets_raw.keys():
			if not _is_rid_key(wallet_key_v):
				return {}
			var rec_v: Variant = wallets_raw[wallet_key_v]
			if not (rec_v is Dictionary):
				return {}
			var rec: Dictionary = rec_v
			var balance_v: Variant = _canonical_int(rec.get("balance", 0))
			var earned_v: Variant = _canonical_int(rec.get("earned", 0))
			var spent_v: Variant = _canonical_int(rec.get("spent", 0))
			if balance_v == null or earned_v == null or spent_v == null:
				return {}
			if int(balance_v) < 0 or int(earned_v) < 0 or int(spent_v) < 0:
				return {}
			var reserve: int = 0
			if rec.has("reserve"):
				var reserve_v: Variant = _canonical_int(rec["reserve"])
				if reserve_v == null or not RESERVE_VALUES.has(int(reserve_v)):
					return {}
				reserve = int(reserve_v)
			wallets_out[str(wallet_key_v)] = {
				"balance": int(balance_v),
				"earned": int(earned_v),
				"spent": int(spent_v),
				"reserve": reserve,
			}
		state["wallets"] = wallets_out
	if previous.has("events"):
		if not (previous["events"] is Array):
			return {}
		var events_raw: Array = previous["events"]
		var events_out: Array[String] = []
		for event_v in events_raw:
			if not (event_v is String):
				return {}
			events_out.append(str(event_v))
		while events_out.size() > MAX_EVENTS:
			events_out.remove_at(0)
		state["events"] = events_out
	return state


## Parses a snapshot people array into rid -> person map; returns null on invalid data, {} for an empty array.
static func _parse_people_array(raw: Variant) -> Variant:
	if not (raw is Array):
		return null
	var people_raw: Array = raw
	var people_out: Dictionary = {}
	for person_v in people_raw:
		if not (person_v is Dictionary):
			return null
		var person: Dictionary = person_v
		var rid_v: Variant = _canonical_int(person.get("rid", null))
		if rid_v == null or int(rid_v) <= 0:
			return null
		var house_v: Variant = person.get("house", null)
		if not (house_v is String):
			return null
		var child_v: Variant = person.get("child", null)
		var child: bool = false
		if typeof(child_v) == TYPE_BOOL:
			child = bool(child_v)
		else:
			var child_int: Variant = _canonical_int(child_v)
			if child_int == null or (int(child_int) != 0 and int(child_int) != 1):
				return null
			child = int(child_int) != 0
		var rid: int = int(rid_v)
		if people_out.has(rid):
			return null
		people_out[rid] = {"rid": rid, "house": str(house_v), "child": child}
	return people_out


## Parses the snapshot fields needed by one command kind without mutating the snapshot; returns {} on invalid data.
static func _parse_snapshot(snapshot: Dictionary, kind: String) -> Dictionary:
	if not snapshot.has("day"):
		return {}
	var day_v: Variant = _canonical_int(snapshot["day"])
	if day_v == null or int(day_v) < 0:
		return {}
	var day: int = int(day_v)
	var parsed: Dictionary = {
		"day": day,
		"gold": 0,
		"ration": 0,
		"sites": {},
		"people": {},
	}
	if kind == "close":
		return parsed
	if kind == "reserve":
		if not snapshot.has("people"):
			return {}
		var people_only: Variant = _parse_people_array(snapshot["people"])
		if people_only == null:
			return {}
		var people_dict: Dictionary = people_only
		parsed["people"] = people_dict
		return parsed
	if not snapshot.has("gold"):
		return {}
	var gold_v: Variant = _canonical_int(snapshot["gold"])
	if gold_v == null or int(gold_v) < 0:
		return {}
	parsed["gold"] = int(gold_v)
	if kind == "day":
		if not snapshot.has("ration"):
			return {}
		var ration_v: Variant = _canonical_int(snapshot["ration"])
		if ration_v == null or int(ration_v) < 0:
			return {}
		parsed["ration"] = int(ration_v)
	if not snapshot.has("sites") or not (snapshot["sites"] is Array):
		return {}
	var sites_raw: Array = snapshot["sites"]
	var sites_out: Dictionary = {}
	for site_v in sites_raw:
		if not (site_v is Dictionary):
			return {}
		var site: Dictionary = site_v
		var key_v: Variant = site.get("key", null)
		if not (key_v is String) or str(key_v).is_empty():
			return {}
		var job_v: Variant = site.get("job", null)
		if not (job_v is String):
			return {}
		var rid_v: Variant = _canonical_int(site.get("rid", null))
		if rid_v == null or int(rid_v) < 0:
			return {}
		var key: String = str(key_v)
		if sites_out.has(key):
			return {}
		sites_out[key] = {"key": key, "job": str(job_v), "rid": int(rid_v)}
	parsed["sites"] = sites_out
	if not snapshot.has("people"):
		return {}
	var people_res: Variant = _parse_people_array(snapshot["people"])
	if people_res == null:
		return {}
	var people_out: Dictionary = people_res
	parsed["people"] = people_out
	return parsed
