## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: welfare. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const TownCatalog = preload("res://content/town.gd")


static func cycle_tax_rate(scene: TownScene) -> void:
	scene.tax_rate_index = (scene.tax_rate_index + 1) % TownCatalog.TAX_RATES.size()


static func get_happiness_work_mult(scene: TownScene) -> float:
	# High happiness (>=75%) boosts work speed up to +30%; low happiness (<40%) reduces efficiency
	return clampf(0.55 + scene.morale * 0.0075, 0.55, 1.30)


static func get_happiness_tax_mult(scene: TownScene) -> float:
	# High happiness boosts tax revenue up to +35%; low happiness reduces tax collection
	return clampf(0.30 + scene.morale * 0.0105, 0.30, 1.35)


static func _tick_happiness(scene: TownScene, dt: float) -> void:
	var active_count := 0
	var sum_fw := 0.0
	var sum_cl := 0.0
	var sum_ent := 0.0
	var sum_faith := 0.0
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion():
			active_count += 1
			sum_fw += (float(v.hunger) + float(v.thirst)) * 0.5
			sum_cl += float(v.clothing_need)
			sum_ent += float(v.entertainment_need)
			sum_faith += float(v.faith_need)

	if active_count <= 0:
		return

	var avg_fw := sum_fw / float(active_count)
	var avg_cl := sum_cl / float(active_count)
	var avg_ent := sum_ent / float(active_count)
	var avg_faith := sum_faith / float(active_count)
	scene.happiness_breakdown["food_water"] = avg_fw
	scene.happiness_breakdown["clothing"] = avg_cl
	scene.happiness_breakdown["entertainment"] = avg_ent
	scene.happiness_breakdown["faith"] = avg_faith

	var target_hap := 0.34 * avg_fw + 0.24 * avg_cl + 0.21 * avg_ent + 0.21 * avg_faith
	if scene.tax_rate_index == 0:
		target_hap += 7.0
	elif scene.tax_rate_index == 2:
		target_hap -= 12.0
	if scene.celebration_buff_timer > 0.0:
		target_hap += 12.0
	target_hap += scene.get_average_house_neighborhood_score()
	target_hap = clampf(target_hap, 5.0, 100.0)
	scene.morale = move_toward(scene.morale, target_hap, dt * 3.0)


static func _tick_taxes(scene: TownScene, dt: float) -> void:
	scene.tax_timer += dt
	if scene.tax_timer < 12.0:
		return
	scene.tax_timer = 0.0
	var tax_cfg: Dictionary = GameData.TAX_RATES[clampi(scene.tax_rate_index, 0, GameData.TAX_RATES.size() - 1)]
	var morale_delta: float = float(tax_cfg["morale_delta"])
	if morale_delta != 0.0:
		scene.adjust_morale(morale_delta)

	# Unhappy villagers refuse to pay full tax; high happiness boosts tax income
	var morale_pay := get_happiness_tax_mult(scene)
	var house_levels := 0.0
	for b in scene.buildings.values():
		if b["type"] == "house":
			house_levels += int(b.get("level", 1)) * scene.get_roadside_tax_mult(b["cell"])
	var base_gold := float(scene.villagers.size()) * 1.4 + float(house_levels) * 2.5
	var tech_gold_mult := scene.get_rank_tax_mult()
	if scene.has_tech("tech_automation"):
		tech_gold_mult += 0.20
	if scene.has_tech("tech_frontier_prosperity"):
		tech_gold_mult += 0.20
	var tax_gold := int(round(base_gold * float(tax_cfg["gold_mult"]) * morale_pay * tech_gold_mult))
	if tax_gold > 0:
		scene.add_resource("gold", tax_gold, scene.get_town_center_pos() + Vector2(0, -14))
