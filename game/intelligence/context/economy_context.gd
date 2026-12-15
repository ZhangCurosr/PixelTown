## Godot 4.5+ · res://tests/test_ai_context_e2e.tscn
## Strict whitelist company/economy context builder excluding unreleased financials and credentials.
extends RefCounted

const ALLOWED_COMPANY_FIELDS: Array[String] = [
	"company_id",
	"name",
	"sector",
	"inventory_summary",
	"public_orders_count",
	"published_quarter_revenue",
	"published_quarter_profit",
]


static func build_company_context(raw_company: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for field in ALLOWED_COMPANY_FIELDS:
		if raw_company.has(field):
			var v: Variant = raw_company[field]
			out[field] = (v as Dictionary).duplicate(true) if v is Dictionary else v
	return out
