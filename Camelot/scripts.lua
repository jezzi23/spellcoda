local _, sc = ...;

local spids                                         = sc.spids;
local class                                         = sc.class;
local classes                                       = sc.classes;
local powers                                        = sc.powers;
local spell_flags                                   = sc.spell_flags;
local talent_idx                                    = sc.talent_idx;

local dummy                                         = sc.utils.dummy;
local class_misc_count                              = sc.utils.class_misc_count;
local talent_pts                                    = sc.talents.talent_pts;
local loadout_changes                               = sc.loadouts.loadout_changes;

local on_talent                                     = sc.scripts.on_talent;
local stages                                        = sc.scripts.stages;
local on_equip                                      = sc.scripts.on_equip;
local on_passive                                    = sc.scripts.on_passive;
local on_buff                                       = sc.scripts.on_buff;
local on_ability                                    = sc.scripts.on_ability;
local tracked_buff                                  = sc.scripts.tracked_buff;

local effect_flags                                  = sc.calc.effect_flags;
local add_extra_effect                              = sc.calc.add_extra_effect;

if class == classes.priest then
    local function heals(spell)
        return bit.band(spell.flags, spell_flags.heal) ~= 0;
    end
    -- divine aegis
    on_talent(431622, {
        matches = function(spell)
            return heals(spell) and spell.direct;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            local flags = bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod);
            local lname = sc.utils.spell_lname(sc.lookups.divine_aegis);
            local pct = 0.01 * dummy("divine_aegis_pct", pts);
            add_extra_effect(stats, flags, 1.0, lname, pct);
            if spell.base_id == spids.penance then
                add_extra_effect(stats, bit.bor(flags, effect_flags.base_on_periodic_effect, effect_flags.is_periodic,
                                                effect_flags.shares_periodic_type), 1.0, lname, pct);
            end
        end,
    });
    -- renewed hope
    local weakened_soul = tracked_buff(sc.lookups.weakened_soul, "friendly");
    on_talent(425280, {
        abilities = { spids.flash_heal, spids.lesser_heal, spids.heal, spids.greater_heal, spids.penance },
        matches = heals,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            if weakened_soul(effects) > 0 then
                stats.extra_crit = stats.extra_crit + 0.01 * dummy("renewed_hope_crit", pts);
            end
        end,
    });
    -- power in light, class_misc counts own holy fire and shadow word: pain on the target
    on_talent(1309969, {
        abilities = { spids.smite, spids.penance },
        matches = function(spell)
            return not heals(spell);
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            if class_misc_count(effects, 0) > 0 then
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * (1 + 0.01 * dummy("power_in_light_pct", pts));
            end
        end,
    });
    -- improved mind flay
    on_talent(1225139, {
        abilities = { spids.mind_flay },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            local growth = 1 + 0.01 * dummy("improved_mind_flay_pct", pts);
            local ticks = math.floor(spell.periodic.dur / spell.periodic.tick_time + 0.5);
            stats.effect_mod_ot = stats.effect_mod_ot * (growth^ticks - 1) / ((growth - 1) * ticks);
            stats.tick_growth = growth;
        end,
    });
    -- early demise
    on_talent(1310076, {
        abilities = { spids.shadow_word_death },
        reads = loadout_changes.enemy_hp,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            if loadout.enemy_hp_perc <= 0.01 * dummy("early_demise_health_pct") then
                stats.extra_crit = stats.extra_crit + 0.01 * dummy("early_demise_crit", pts);
            end
        end,
    });
elseif class == classes.paladin then
    -- boundless light
    local oath_of_light = tracked_buff(spids.oath_of_light, "friendly", true);
    on_talent(1328550, {
        abilities = { spids.holy_shock },
        matches = function(spell)
            return bit.band(spell.flags, spell_flags.heal) ~= 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            if oath_of_light(effects) == 0 then
                stats.extra_crit = stats.extra_crit + 0.01 * dummy("boundless_light_crit", pts);
            end
        end,
    });
elseif class == classes.shaman then
    local weapon_flags = bit.bor(sc.comp_flags.applies_mh, sc.comp_flags.applies_oh, sc.comp_flags.applies_ranged);
    on_buff(sc.lookups.water_shield, {
        unit = "player",
        matches = function(spell)
            return spell.direct ~= nil and spell.direct.school1 ~= sc.schools.physical and
                bit.band(spell.direct.flags, weapon_flags) == 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout)
            stats.resource_refund_mul_crit = stats.resource_refund_mul_crit +
                0.01 * dummy("water_shield_mana_pct") * loadout.resources_max[powers.mana];
        end,
    });
elseif class == classes.mage then
    -- class_misc tracks freeze effects
    on_ability(spids.ice_lance, {
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            if class_misc_count(effects, 0) > 0 then
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * (1 + 0.01 * dummy("ice_lance_frozen_pct"));
            end
        end,
    });
    local function harmful(spell)
        return bit.band(spell.flags, bit.bor(spell_flags.heal, spell_flags.absorb)) == 0;
    end
    -- fire power
    on_talent(11124, {
        matches = function(spell)
            local comp = spell.direct or spell.periodic;
            return harmful(spell) and (comp.school1 == sc.schools.fire or comp.school2 == sc.schools.fire);
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            stats.spell_dmg_mod_mul = stats.spell_dmg_mod_mul *
                (1 + 0.01 * dummy("fire_power_pct", pts) * math.min(4, class_misc_count(effects, 1)));
        end,
    });
    on_ability(spids.arcane_wrath, {
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            stats.extra_spell_power = stats.extra_spell_power +
                0.01 * dummy("arcane_wrath_mana_pct") * (loadout.resources_max[powers.mana] + effects.raw.mana);
        end,
    });
    on_ability(spids.mana_shield, {
        stage = stages.result,
        run = function(stats, spell, loadout, effects, count, eval_flags, info)
            local pts = talent_pts(effects, talent_idx.arcane_shielding);
            local drain_mod = (pts ~= 0 and 0.01 * dummy("arcane_shielding_pct", pts)) or 0;
            stats.cost = stats.cost + 2 * info.min_noncrit_if_hit1 * (1.0 + drain_mod);
        end,
    });
elseif class == classes.druid then
    local rejuvenation = tracked_buff(spids.rejuvenation, "friendly", true);
    -- idol of rejuvenation
    on_equip(27853, {
        abilities = { spids.regrowth, spids.regrowth_2 },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            if rejuvenation(effects) > 0 then
                stats.effect_mod = stats.effect_mod * (1 + 0.01 * dummy("increased_regrowth_healing_pct"));
            end
        end,
    });
    -- bloom, assumes the heal over time runs its full duration and the heal crits like the spell
    on_talent(1328621, {
        abilities = { spids.rejuvenation, spids.rejuvenation_2, spids.regrowth, spids.regrowth_2 },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            local spirit = loadout.stats[sc.attr.spirit] + effects.by_attr.stat_flat[sc.attr.spirit];
            add_extra_effect(stats, bit.bor(effect_flags.use_flat, effect_flags.flat_crits), 1.0,
                             sc.utils.spell_lname(sc.lookups.bloom), 0.01 * dummy("bloom_pct") * spirit);
        end,
    });
    -- rend and tear, class_misc tracks bleeds on the target, a bleed of the ability itself always counts
    on_talent(1223246, {
        matches = function(spell)
            local comp = spell.direct or spell.periodic;
            return comp and comp.school1 == sc.schools.physical and bit.band(spell.flags, spell_flags.heal) == 0 and
                spell.base_id ~= sc.auto_attack_spell_id;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            local mul = 1 + 0.01 * dummy("rend_and_tear_pct", pts);
            if class_misc_count(effects, 1) > 0 then
                stats.effect_mod = stats.effect_mod * mul;
            end
            stats.effect_mod_ot = stats.effect_mod_ot * mul;
        end,
    });
    -- omen of clarity, procs per minute of landed hits with a proc cooldown: the chance the next cast is free
    local omen_ppm = 2.0; -- unconfirmed: community combat log tests
    local clearcast_spells, cost_cut = sc.scripts.clearcast_buff(16870);
    on_passive(16864, {
        abilities = clearcast_spells,
        stage = stages.cost,
        run = function(stats, spell, loadout, effects)
            local ppm = omen_ppm;
            local cooldown = 0.001 * dummy("omen_of_clarity_cooldown_ms");
            -- moonkin form
            if loadout.shapeshift == 5 then
                ppm = ppm * (1 + 0.01 * dummy("moonkin_form_omen_chance_pct"));
                cooldown = cooldown * (1 + 0.01 * dummy("moonkin_form_omen_cooldown_pct"));
            end
            local t = math.max(stats.cast_time, stats.gcd);
            local hit = (spell.direct and stats.hit) or (1.0 - stats.miss_ot);
            -- one proc per cooldown and then the wait for the next landed roll
            stats.clearcast_p = stats.clearcast_p + cost_cut * math.min(1.0, t / (cooldown + 60 / (ppm * hit)));
        end,
    });
elseif class == classes.warlock then
    -- soul siphon, class_misc counts the player's corruption, siphon life and bane of agony on the target
    on_talent(17804, {
        abilities = { spids.drain_life, spids.drain_soul, spids.wrack },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            stats.target_vuln_mod_mul = stats.target_vuln_mod_mul *
                (1 + 0.01 * dummy("soul_siphon_pct", pts) * math.min(3, effects.raw.class_misc));
        end,
    });
    -- demonic brand: the Imp's brand is Fire, every other demon's Shadow (in game knowledge);
    -- Master Demonologist adds its Fire % to the Imp's, its Shadow % to the Succubus / Incubus' (vars 1017 / 1018)
    local imp_family, succubus_family = 23, 17;
    local brand_flags = bit.bor(effect_flags.optimistic, effect_flags.no_threat, effect_flags.scales_with_hit);
    on_talent(1293695, {
        abilities = { spids.searing_pain },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            if loadout.pet_family == 0 then
                return;
            end
            local brand_id, md_dummy = sc.lookups.demonic_brand_shadow, "master_demonologist_shadow_pct";
            if loadout.pet_family == imp_family then
                brand_id, md_dummy = sc.lookups.demonic_brand_fire, "master_demonologist_fire_pct";
            end
            local brand = sc.desc_damage[brand_id];
            local school = brand.school;

            local mul = effects.mul.by_school.vuln_mod[school];
            local unholy_pts = talent_pts(effects, talent_idx.unholy_power);
            if unholy_pts ~= 0 then
                mul = mul * (1 + 0.01 * dummy("unholy_power_pct", unholy_pts));
            end
            local md_pts = talent_pts(effects, talent_idx.master_demonologist);
            if md_pts ~= 0 and (loadout.pet_family == imp_family or loadout.pet_family == succubus_family) then
                mul = mul * (1 + 0.01 * dummy(md_dummy, md_pts));
            end

            local sp = loadout.spell_dmg_by_school[school] + effects.by_school.sp_dmg_flat[school];
            local lvl = math.max(brand.lvl_min, math.min(loadout.lvl, brand.lvl_max));
            local scaled = brand.per_lvl * lvl + brand.coef * sp;
            -- no hit roll: the brand's damage always hits and a missed pet attack keeps its charge;
            -- crit is the warlock's baseline school crit, which pets are meant to inherit, for 150% -- unconfirmed
            local _, crit, avg_resi = sc.calc.school_stats(school, loadout, effects);
            local min = (brand.min + scaled) * mul * (1 - avg_resi);
            local max = (brand.max + scaled) * mul * (1 - avg_resi);
            sc.calc.add_extra_effect_own(stats, 1.0, sc.utils.spell_lname(sc.lookups.demonic_brand), min, max,
                                         1.5 * min, 1.5 * max, 1.0 - crit, crit, school, 1.0, 0, 1.0,
                                         dummy("demonic_brand_charges", pts), brand_flags);
        end,
    });
elseif class == classes.rogue then
    for _, name in ipairs({ "ghostly_strike", "hemorrhage" }) do
        local dagger_pct, weapon_pct = dummy(name.."_dagger_weapon_pct"), dummy(name.."_weapon_pct");
        on_ability(spids[name], {
            stage = stages.modifiers,
            run = function(stats, spell, loadout, effects)
                if effects.raw.wpn_subclass_mh == 15 then
                    stats.base_mod = stats.base_mod * dagger_pct / weapon_pct;
                end
            end,
        });
    end
elseif class == classes.warrior then
    -- unbridled wrath
    on_talent(12322, {
        matches = function(spell)
            local direct = spell.direct;
            return spell.power_type == powers.rage and direct ~= nil and direct.school1 == sc.schools.physical and
                bit.band(direct.flags, sc.comp_flags.no_attack) == 0 and
                bit.band(spell.flags, spell_flags.requires_ranged_slot) == 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            stats.resource_refund_mul_hit = stats.resource_refund_mul_hit +
                0.01 * dummy("unbridled_wrath_chance", pts) * 0.1 * dummy("unbridled_wrath_rage");
        end,
    });
    -- dual wield specialization
    on_talent(23584, {
        abilities = { sc.auto_attack_spell_id },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts, eval_flags)
            if bit.band(eval_flags, sc.calc.evaluation_flags.isolate_oh) ~= 0 then
                stats.rage_from_damage_mod = stats.rage_from_damage_mod +
                    0.01 * dummy("dual_wield_specialization_rage_pct", pts);
            end
        end,
    });
end
