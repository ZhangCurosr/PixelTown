## Godot 4.5+ · res://tests/test_ai_offline_e2e.tscn
## Deterministic offline fallback provider producing local dialogue, fact templates, keep-plan, or skip-ambient.
## Zero network, credential, or TownScene dependencies.
extends RefCounted

const ProviderContract = preload("res://intelligence/providers/provider_contract.gd")

const MODE_LOCAL_LINE: String = "local_dialogue"
const MODE_FACT_TEMPLATE: String = "fact_template"
const MODE_KEEP_PLAN: String = "keep_plan"
const MODE_SKIP_AMBIENT: String = "skip_ambient"


static func get_capabilities() -> Dictionary:
	return {
		"provider_id": "offline",
		"model_id": "local-rules-v1",
		"structured_output": true,
		"streaming": false,
		"has_credentials": true,
	}


static func resolve_local(task: String, minimal_ctx: Dictionary, fallback_reason: String = "offline_mode") -> Dictionary:
	var char_d: Dictionary = minimal_ctx.get("character", {}) if minimal_ctx.get("character") is Dictionary else {}
	var cname: String = str(char_d.get("name", "镇民"))
	var known: Dictionary = minimal_ctx.get("known_facts", {}) if minimal_ctx.get("known_facts") is Dictionary else {}
	var state_d: Dictionary = minimal_ctx.get("current_state", {}) if minimal_ctx.get("current_state") is Dictionary else {}

	match task:
		"ambient", "chatter":
			return {
				"ok": true,
				"mode": MODE_SKIP_AMBIENT,
				"text": "",
				"candidates": [],
				"fallback_reason": fallback_reason,
				"skipped": true,
			}
		"planning", "diplomacy", "enterprise":
			return {
				"ok": true,
				"mode": MODE_KEEP_PLAN,
				"text": "%s决定按既有计划稳妥推进，重要抉择仍留待玩家确认。" % cname,
				"candidates": [{"action": "keep_current_plan", "reason": fallback_reason}],
				"fallback_reason": fallback_reason,
				"skipped": false,
			}
		"newspaper", "teaching", "reflection", "summary":
			var fact_parts: Array[String] = []
			var keys: Array = known.keys()
			keys.sort()
			for k in keys:
				fact_parts.append("%s=%s" % [str(k), str(known[k])])
			var summary: String = "今日记录（%s）：%s" % [str(state_d.get("season", "本季")), "、".join(fact_parts) if not fact_parts.is_empty() else "按常例运转"]
			return {
				"ok": true,
				"mode": MODE_FACT_TEMPLATE,
				"text": summary,
				"candidates": [],
				"fallback_reason": fallback_reason,
				"skipped": false,
			}
		_:
			var weather_txt: String = str(known.get("weather", state_d.get("season", "今日")))
			var line: String = "%s：眼下正值%s，手头营生照常运转，若有急事我会立刻照应。" % [cname, weather_txt]
			return {
				"ok": true,
				"mode": MODE_LOCAL_LINE,
				"text": line,
				"candidates": [],
				"fallback_reason": fallback_reason,
				"skipped": false,
			}


func invoke(minimal_ctx: Dictionary) -> Dictionary:
	var task: String = str(minimal_ctx.get("task", "character_dialogue"))
	var reason: String = str(minimal_ctx.get("fallback_reason", "offline_mode"))
	var local_res: Dictionary = resolve_local(task, minimal_ctx, reason)
	return ProviderContract.make_provider_result(
		true,
		"offline",
		"local-rules-v1",
		str(local_res["text"]),
		ProviderContract.ERR_NONE,
		{
			"reason": reason,
			"candidates": local_res.get("candidates", []),
			"structured": {"mode": str(local_res["mode"])},
			"usage": {"known": true, "prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0},
		}
	)
