local _, sc = ...;

local L                                             = sc.L;

local attr                                          = sc.attr;
local spells                                        = sc.spells;
local spids                                         = sc.spids;
local schools                                       = sc.schools;
local class                                         = sc.class;
local classes                                       = sc.classes;
local powers                                        = sc.powers;
local spell_flags                                   = sc.spell_flags;
local comp_flags                                    = sc.comp_flags;
local lookups                                       = sc.lookups;
local class_buffs                                   = sc.class_buffs;
local auto_attack_spell_id                          = sc.auto_attack_spell_id;
local auto_wand_spell_id                            = sc.auto_wand_spell_id;

local spell_cost                                    = sc.utils.spell_cost;
local spell_cast_time                               = sc.utils.spell_cast_time;
local best_rank_by_lvl                              = sc.utils.best_rank_by_lvl;
local spell_lname                                   = sc.utils.spell_lname;
local highest_learned_rank                          = sc.utils.highest_learned_rank;
local dummy                                         = sc.utils.dummy;
local combat_ratings                                = sc.utils.combat_ratings;
local client_matches                                = sc.utils.client_matches;
local client_flags                                  = sc.client_flags;
local min_spell_miss                                = client_matches(client_flags.forever) and 0.0 or 0.01;

local bit_band                                      = bit.band;
local bit_bor                                       = bit.bor;
local bit_bnot                                      = bit.bnot;
local bit_lshift                                    = bit.lshift;
local bit_rshift                                    = bit.rshift;
local math_min                                      = math.min;
local math_max                                      = math.max;
local math_floor                                    = math.floor;
local math_ceil                                     = math.ceil;

local config                                        = sc.config;

local manual_effects_zero_diff                      = sc.loadouts.manual_effects_zero_diff;
local effects_add_manual_diff                       = sc.loadouts.effects_add_manual_diff;
local effects_finalize_forced                       = sc.loadouts.effects_finalize_forced;
local empty_effects                                 = sc.loadouts.empty_effects;
local cpy_effects                                   = sc.loadouts.cpy_effects;
local effects_save_diff_written                     = sc.loadouts.effects_save_diff_written;
local effects_restore_diff_written                  = sc.loadouts.effects_restore_diff_written;
local loadout_read_id                               = sc.loadouts.loadout_read_id;
local apply_effect                                  = sc.loadouts.apply_effect;
local loadout_flags                                 = sc.loadouts.loadout_flags;
local loadout_changes                               = sc.loadouts.loadout_changes;

local num_set_pieces                                = sc.equipment.num_set_pieces;
local feral_skill                                   = sc.equipment.feral_skill;

local get_buff                                      = sc.buffs.get_buff;
local get_buff_by_lname                             = sc.buffs.get_buff_by_lname;

local dps_per_ap                                    = sc.scaling.dps_per_ap;
local spirit_mana_regen                             = sc.utils.spirit_mana_regen;
local cr_weights                                    = sc.scaling.cr_weights;

local effect_flags                                  = sc.calc.effect_flags;
local add_extra_effect                              = sc.calc.add_extra_effect;
local add_extra_effect_own                          = sc.calc.add_extra_effect_own;
local indexed_keys                                  = sc.calc.indexed_keys;
local school_keys                                   = indexed_keys.school;

local talent_pts                                    = sc.talents.talent_pts;
local talent_idx                                    = sc.talent_idx;

local gcd_max                                       = sc.mechanics.gcd;
local gcd_min                                       = sc.mechanics.gcd_min;
local haste_reduces_gcd                             = sc.mechanics.haste_reduces_gcd;
local gcd_uses_cast_haste                           = sc.mechanics.gcd_uses_cast_haste;
local client_class_stats_spell                      = sc.mechanics.client_class_stats_spell;
local client_special_abilities                      = sc.mechanics.client_special_abilities;
local client_class_cast_time                       = sc.mechanics.client_class_cast_time;
local stats_glance                                  = sc.mechanics.stats_glance;
local caster_coef_multiplier                        = sc.mechanics.caster_coef_multiplier;
local client_changing_reads                         = sc.mechanics.client_changing_reads;
local client_spell_res                              = sc.mechanics.client_spell_res;

--------------------------------------------------------------------------------
local calc = sc.calc;

local info_buffer = {};
local stats_buffer = { clearcast_on_crit_lookback_len = 0, becomes_instant_p = 0, extra_cast_time_flat = 0 };

local secondary_info = {};
local secondary_stats = {};

-- own evaluation tables: the off hand evaluation of dual wield attacks uses secondary_info
local on_hit = {
    info = {},
    stats = {},
    extra_ap = 0,
    cache = {mh = {}, oh = {}, ranged = {}},
    cache_read_id = -1,
    cache_loadout = nil,
    cache_flags = -1,
    special_attack = nil,
};

local fight_types   = {
    repeated_casts = 1,
    cast_until_oom = 2
};

local CR_DEFENSE_SKILL                  = combat_ratings.CR_DEFENSE_SKILL;
local CR_DODGE                          = combat_ratings.CR_DODGE;
local CR_PARRY                          = combat_ratings.CR_PARRY;
local CR_BLOCK                          = combat_ratings.CR_BLOCK;
local CR_HIT_MELEE                      = combat_ratings.CR_HIT_MELEE;
local CR_HIT_RANGED                     = combat_ratings.CR_HIT_RANGED;
local CR_CRIT_MELEE                     = combat_ratings.CR_CRIT_MELEE;
local CR_CRIT_RANGED                    = combat_ratings.CR_CRIT_RANGED;
local CR_HASTE_MELEE                    = combat_ratings.CR_HASTE_MELEE;
local CR_HASTE_RANGED                   = combat_ratings.CR_HASTE_RANGED;
local CR_EXPERTISE                      = combat_ratings.CR_EXPERTISE;
local CR_HIT_SPELL                      = combat_ratings.CR_HIT_SPELL;
local CR_CRIT_SPELL                     = combat_ratings.CR_CRIT_SPELL;
local CR_HASTE_SPELL                    = combat_ratings.CR_HASTE_SPELL;
local CR_RESILIENCE_CRIT_TAKEN          = combat_ratings.CR_RESILIENCE_CRIT_TAKEN;
local CR_RESILIENCE_PLAYER_DAMAGE_TAKEN = combat_ratings.CR_RESILIENCE_PLAYER_DAMAGE_TAKEN;

local evaluation_flags = {
    assume_single_effect                    = bit_lshift(1, 1),
    isolate_periodic                        = bit_lshift(1, 2),
    isolate_direct                          = bit_lshift(1, 3),
    isolate_mh                              = bit_lshift(1, 4),
    isolate_oh                              = bit_lshift(1, 5),
    stat_weights                            = bit_lshift(1, 6),

    -- To ignore when e.g. heroic strike normally uses expectation as gains over normal attack
    expectation_of_self                     = bit_lshift(1, 7),

    fix_weapon_skill_to_level               = bit_lshift(1, 8),
    at_max_mana                             = bit_lshift(1, 9),
    at_max_hp                               = bit_lshift(1, 10), -- player hp
    no_on_hit_procs                         = bit_lshift(1, 11),

    -- combo points value shifted, reserve 3 bits for max 5 points
    num_combo_points_bit_start              = 20,
    --COMBO_POINT_RESERVED                  = 21,
    --COMBO_POINT_RESERVED                  = 22
};

local heal_or_absorb_flags      = bit_bor(spell_flags.heal, spell_flags.absorb);
local finishing_move_flags      = bit_bor(spell_flags.finishing_move_dmg, spell_flags.finishing_move_dur);
local unmitigated_comp_flags    = bit_bor(comp_flags.ignores_mitigation, comp_flags.bleed);
local unavoidable_comp_flags    = bit_bor(comp_flags.no_active_defense, comp_flags.no_attack);
local dual_wield_flags          = bit_bor(comp_flags.applies_mh, comp_flags.applies_oh);
local isolate_hand_flags        = bit_bor(evaluation_flags.isolate_mh, evaluation_flags.isolate_oh);
local flat_effect_flags         = bit_bor(effect_flags.use_flat, effect_flags.add_flat);

local function mandatory_flags_by_spell(comp)
    local flags = 0;
    if bit_band(comp.flags, comp_flags.applies_mh) == 0 and
        bit_band(comp.flags, comp_flags.applies_oh) ~= 0 then

        flags = bit_bor(flags, evaluation_flags.isolate_oh);
    end

    return flags;
end

local function spell_miss(lvl, lvl_target, hit, pvp)
    local base_miss = 0;
    local each_lvl_miss = 0.11;
    if pvp then
        each_lvl_miss = 0.07;
    end

    if lvl_target - lvl > 2 then
        base_miss = 0.06 + each_lvl_miss * (lvl_target - lvl - 2);
    else
        base_miss = 0.04 + 0.01 * (lvl_target - lvl);
    end

    return math_min(0.99, math_max(min_spell_miss, base_miss - hit));
end

local function npc_lvl_resi_base(self_lvl, target_lvl)
    -- higher lvl npcs always have impenetrable base resistance for non binary spells
    return math_floor(self_lvl * math_max(0, target_lvl - self_lvl) * 2 / 15);
end

local function target_avg_magical_res_binary(self_lvl, target_res)
    return math_min(0.75, 0.75 * (target_res / (math_max(self_lvl * 5, 100))))
end

local function target_avg_magical_mitigation_non_binary(self_lvl, target_res)
    -- adjusted according to @src: https://royalgiraffe.github.io/resist-guide
    local resi_to_cap_ratio = target_res / (math_max(self_lvl * 5, 100));
    local beyond_half_resist_falloff = (3 / 16) * math_max(0, resi_to_cap_ratio - 2 / 3);
    return math_min(0.75, 0.75 * resi_to_cap_ratio - beyond_half_resist_falloff)
end

local function est_coef_from_rank(spell)
    -- Strange item effects behind a server script that varies effect by rank
    -- on "up to x effect" descriptions. Approximate this with interpolation between 1st and nth rank
    local coef_est;
    local max_rank = spells[sc.rank_seqs[spell.base_id][#sc.rank_seqs[spell.base_id]]].rank;
    if spell.rank > 0 then
        coef_est = spell.rank / max_rank;
    end
    return coef_est;
end

local function spell_miss_calc(extra_hit, avg_resi, loadout, spell)
    local final_miss = 0;
    local final_avg_resi = avg_resi;

    local target_is_pvp = bit_band(loadout.flags, loadout_flags.target_pvp) ~= 0;
    final_miss = spell_miss(loadout.lvl, loadout.target_lvl, extra_hit, target_is_pvp);
    if bit_band(spell.flags, heal_or_absorb_flags) ~= 0 then
        final_miss = 0.0;
    elseif bit_band(spell.flags, spell_flags.binary) ~= 0 and avg_resi >= 0 then
        -- @src: https://royalgiraffe.github.io/resist-guide
        -- binary spells will have lower hit chance against higher resistances
        -- rather than partial resists
        local base_miss = spell_miss(loadout.lvl, loadout.target_lvl, 0.0, target_is_pvp);
        final_miss = math_max(min_spell_miss, base_miss + (1.0 - base_miss) * avg_resi - extra_hit);
        final_avg_resi = 0.0;
    end

    return final_miss, final_avg_resi;
end

local special_abilities;

-- TODO forever-transition: assumed, not verified in game: forms swing at a fixed speed
--      (bear 2.5, cat 1.0) and the weapon's damage is scaled to that speed
local feral_form_speed = {[1] = 2.5, [3] = 1.0};

-- main hand min, max and delay, as the attack uses them
local function mh_weapon(loadout, effects)
    local min = effects.raw.wpn_min_mh;
    local max = effects.raw.wpn_max_mh;
    local delay = effects.raw.wpn_delay_mh;
    local form_speed = loadout.shapeshift_feral_skill ~= 0 and feral_form_speed[loadout.shapeshift];
    if form_speed then
        if delay ~= 0 then
            min = min*form_speed/delay;
            max = max*form_speed/delay;
        end
        return min, max, form_speed;
    end
    if delay == 0 then
        delay = 2.0;
    end
    return min, max, delay;
end


-- For physical mechanics, formulas are based on this
-- @src: https://github.com/magey/classic-warrior/wiki/Attack-table
local function stats_attack_skill(comp, spell, loadout, effects, eval_flags)
    if comp.school1 ~= schools.physical and
        bit_band(spell.flags, spell_flags.requires_ranged_slot) == 0 then
        return 0, nil;
    end


    local skill = 0;
    local wpn_skill;
    local subclass = nil;

    if loadout.shapeshift_feral_skill ~= 0 then
        subclass = sc.feral_skill_as_wpn_subclass_hack;
        wpn_skill = feral_skill(loadout);
    else
        if bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0 and
            bit_band(comp.flags, comp_flags.applies_oh) ~= 0 then
            subclass = effects.raw.wpn_subclass_oh;
        elseif bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0 then
            --if bit_band(comp.flags, comp_flags.applies_ranged) == 0 then
            --end
            subclass = effects.raw.wpn_subclass_ranged;
        else
            subclass = effects.raw.wpn_subclass_mh;
        end
        wpn_skill = loadout.wpn_skills[subclass];
    end

    if wpn_skill then
        skill = skill + wpn_skill;
    else
        --skill = skill +  loadout.lvl * 5;
        wpn_skill = 0;
    end

    local sheet_skill;
    if subclass == effects.raw.wpn_subclass_oh then
        -- sheet always bases off main hand when there is offhand
        sheet_skill = loadout.wpn_skills[effects.raw.wpn_subclass_mh];
        if not sheet_skill then
            sheet_skill = 1;
        end
    else
        sheet_skill = wpn_skill;
    end

    for mask, v in pairs(effects.wpn_subclass.skill_flat) do
        if bit_band(mask, bit_lshift(1, subclass)) ~= 0 then
            skill = skill + v;
        end
    end

    if loadout.shapeshift_feral_skill ~= 0 then
        subclass = nil;
    elseif bit_band(eval_flags, evaluation_flags.fix_weapon_skill_to_level) ~= 0 or effects.raw.wpn_skill_to_lvl ~= 0 then
        skill = skill - wpn_skill + loadout.lvl * 5;
    end
    return skill, sheet_skill, subclass;
end

local function stats_crit(extra, attack_skill, attack_skill_sheet, attack_subclass, bid, comp, spell, loadout, effects)

    local crit = (effects.ability.crit[bid] or 0) + extra;

    if bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0 or
        (comp.school1 == schools.physical and bit_band(comp.flags, comp_flags.no_attack) == 0) then

        if bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0 then
            if comp.school1 ~= schools.physical then
                crit = crit + effects.by_school.crit[comp.school1] +
                    effects.by_school.crit_forced[comp.school1];
            end
            -- rating may come from diffed loadout
            crit = crit +
                loadout.ranged_crit
                -
                0.0004*(attack_skill_sheet - 5*loadout.lvl) -- remove this component baked into sheet crit, added later corrected
                +
                0.01*effects.raw.ranged_crit_rating_flat/(loadout.cr_scaling * cr_weights[CR_CRIT_RANGED]);
        else
            crit = crit +
            loadout.melee_crit
            -
            0.0004*(attack_skill_sheet - 5*loadout.lvl) -- remove this component baked into sheet crit, added later corrected
            +
            0.01*effects.raw.melee_crit_rating_flat/(loadout.cr_scaling * cr_weights[CR_CRIT_MELEE]);

        end
        local wpn_subclass_crit_active = 0.0;
        local wpn_subclass_crit_forced = 0.0;
        if attack_subclass then
            for mask, v in pairs(effects.wpn_subclass.phys_crit) do
                if bit_band(mask, bit_lshift(1, attack_subclass)) ~= 0 then
                    wpn_subclass_crit_active = wpn_subclass_crit_active + v;
                end
            end
            for mask, v in pairs(effects.wpn_subclass.phys_crit_forced) do
                if bit_band(mask, bit_lshift(1, attack_subclass)) ~= 0 then
                    wpn_subclass_crit_forced = wpn_subclass_crit_forced + v;
                end
            end
        end

        crit = crit + effects.raw.phys_crit_forced + wpn_subclass_crit_forced;

        if bit_band(loadout.flags, loadout_flags.target_pvp) == 0 then
            local base_skill = math_min(attack_skill, loadout.lvl*5);
            local diff = base_skill - loadout.target_defense;
            if diff < 0 then
                crit = crit + diff * 0.002;
            else
                crit = crit + diff * 0.0004;
            end
        else
            crit = crit + (attack_skill - loadout.target_defense) * 0.0004;
        end
    else
        crit = crit + loadout.spell_crit_by_school[comp.school1] +
            effects.by_school.crit_forced[comp.school1] +
            0.01*effects.raw.spell_crit_rating_flat/(loadout.cr_scaling * cr_weights[CR_CRIT_SPELL]);
        local i = 2;
        while (comp[school_keys[i]]) do
            local s = comp[school_keys[i]];
            crit = crit + loadout.spell_crit_by_school[s] + effects.by_school.crit_forced[s]
                - (loadout.spell_crit_by_school[schools.physical] + effects.by_school.crit_forced[schools.physical])
            i = i + 1;
        end
    end

    if bit_band(spell.flags, heal_or_absorb_flags) == 0 then
        crit = crit
            -
            (0.01*loadout.target_pvpres/(loadout.cr_scaling * cr_weights[combat_ratings.CR_RESILIENCE_CRIT_TAKEN]));
    end

    if bit_band(comp.flags, comp_flags.cant_crit) ~= 0 and
        (not effects.ability.ignore_cant_crit[bid] or
         effects.ability.ignore_cant_crit[bid] == 0) then
        crit = 0;
    end
    return math_min(math_max(crit, 0.0), 1.0);
end

local function stats_crit_mod(attack_subclass, bid, comp, spell, loadout, effects)

    local base_crit_mod = 0.5;
    local crit_mod_extra = 0;
    local crit_bonus_mod = effects.ability.crit_mod[bid] or 0.0;
    if comp.school1 == schools.physical or
        bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0 then
        base_crit_mod = 1.0;

        if attack_subclass then
            for mask, v in pairs(effects.wpn_subclass.phys_crit_mod) do
                if bit_band(mask, bit_lshift(1, attack_subclass)) ~= 0 then
                    crit_mod_extra = crit_mod_extra + v;
                end
            end
        end

    end

    if bit_band(spell.flags, heal_or_absorb_flags) == 0 then
        crit_mod_extra = crit_mod_extra + effects.by_school.crit_mod[comp.school1];
        local i = 2;
        while (comp[school_keys[i]]) do
            crit_mod_extra = crit_mod_extra + effects.by_school.crit_mod[comp[school_keys[i]]] -
                effects.by_school.crit_mod[schools.physical];
            i = i + 1;
        end

        if loadout.target_creature_mask ~= 0 then
            for mask, v in pairs(effects.creature.crit_mod) do
                if bit_band(mask, loadout.target_creature_mask) ~= 0 then
                    crit_mod_extra = crit_mod_extra + v;
                end
            end
        end
    elseif bit_band(spell.flags, spell_flags.heal) ~= 0 then
        crit_bonus_mod = crit_bonus_mod + effects.by_school.heal_crit_mod[comp.school1];
    end

    base_crit_mod = (1.0 + base_crit_mod) * (1.0 + crit_mod_extra) - 1.0;

    local final_crit_mod = 1.0 + base_crit_mod * (1.0 + crit_bonus_mod);

    if bit_band(spell.flags, heal_or_absorb_flags) == 0 then
        final_crit_mod = final_crit_mod
            *
            (1.0 - math_max(0, math_min(0.33, 0.01*loadout.target_pvpres/(loadout.cr_scaling * cr_weights[combat_ratings.CR_RESILIENCE_PLAYER_DAMAGE_TAKEN]))));
    end

    return final_crit_mod;
end

-- terms (tooltip only) gets the parts of the resistance
local function stats_res(comp, spell, loadout, effects, terms)

    local target_resi = 0;
    local target_avg_mitigated = 0;

    if comp.school1 == schools.physical or
        bit_band(spell.flags, heal_or_absorb_flags) ~= 0 then

        return target_resi, target_avg_mitigated;
    end

    if client_spell_res then
        return client_spell_res(comp, spell, loadout, effects, terms);
    end

    local base_resi = 0;
    if bit_band(loadout.flags, loadout_flags.target_pvp) == 0 and
        bit_band(spell.flags, spell_flags.requires_ranged_slot) == 0 then
        base_resi = npc_lvl_resi_base(loadout.lvl, loadout.target_lvl);
    end
    local by_school = effects.by_school;
    local res_pen_flat = by_school.target_res_flat[comp.school1] + by_school.pierce_flat[comp.school1];
    local i = 2;
    while (comp[school_keys[i]]) do
        local school = comp[school_keys[i]];
        res_pen_flat = math_max(res_pen_flat, by_school.target_res_flat[school] + by_school.pierce_flat[school]);
        i = i + 1;
    end
    local resi = (1.0 + by_school.target_res[comp.school1]) * (loadout.target_res + res_pen_flat);

    if bit_band(spell.flags, spell_flags.binary) ~= 0 then
        target_resi = math_min(loadout.lvl * 5,
            math_max(0, resi));
        target_avg_mitigated = target_avg_magical_res_binary(loadout.lvl, target_resi);
    else
        target_resi = math_min(loadout.lvl * 5,
            math_max(base_resi, resi + base_resi));
        target_avg_mitigated = target_avg_magical_mitigation_non_binary(loadout.lvl, target_resi);
    end
    if bit_band(comp.flags, comp_flags.dot_resi_pen) ~= 0 then
        -- ticks roll against a tenth of the resistance, the curve's linear part
        target_avg_mitigated = 0.1 * target_avg_magical_res_binary(loadout.lvl, target_resi);
    end

    if terms then
        local school = comp.school1;
        i = 2;
        while (comp[school_keys[i]]) do
            local s = comp[school_keys[i]];
            if by_school.target_res_flat[s] + by_school.pierce_flat[s] >
                by_school.target_res_flat[school] + by_school.pierce_flat[school] then
                school = s;
            end
            i = i + 1;
        end
        terms.res = loadout.target_res;
        terms.debuff = by_school.target_res_flat[school];
        terms.pierce = by_school.pierce_flat[school];
        terms.scale = 1.0 + by_school.target_res[comp.school1];
        terms.pierce_after_floor = false;
        terms.lvl_res = 0;
        if bit_band(spell.flags, spell_flags.binary) == 0 then
            terms.lvl_res = base_resi;
        end
        terms.roll = target_resi / math_max(loadout.lvl * 5, 100);
        terms.tenth = bit_band(comp.flags, comp_flags.dot_resi_pen) ~= 0;
        terms.no_bonus = false;
        if terms.tenth then
            terms.roll = terms.roll * 0.1;
        end
    end

    return target_resi, target_avg_mitigated;
end

-- gap: the target's defense above the attack skill
local avoid_parts = {};
function avoid_parts.miss(loadout, gap)
    local miss;
    if gap >= 11 then
        miss = 0.05
            +
            gap * 0.002
            +
            (gap - 10) * 0.002

    else
        miss = 0.05 + gap * 0.001;
    end
    if bit_band(loadout.flags, loadout_flags.target_pvp) ~= 0 then
        miss = 0.05 + gap * 0.04;
    elseif loadout.target_lvl < 10 then
        miss = miss * loadout.target_lvl * 0.1;
    end
    return miss;
end
function avoid_parts.dual_wield(bid, effects)
    if effects.raw.wpn_delay_oh > 0 and bid == auto_attack_spell_id then
        return 0.19;
    end
    return 0.0;
end
function avoid_parts.dodge(loadout, gap)
    if bit_band(loadout.flags, loadout_flags.target_pvp) ~= 0 then
        return gap * 0.0004;
    end
    return 0.05 + gap * 0.001;
end
function avoid_parts.parry(loadout)
    local parry = 0.05;
    local lvl_diff = loadout.target_lvl - loadout.lvl;
    if lvl_diff >= 3 then
        parry = 0.14;
    elseif lvl_diff >= 1 and lvl_diff <= 2 then
        parry = parry + lvl_diff*0.01;
    end
    return parry;
end
function avoid_parts.expertise(comp, loadout, effects)
    local expertise = loadout.expertise_mh;
    if bit_band(comp.flags, comp_flags.applies_mh) == 0 and bit_band(comp.flags, comp_flags.applies_oh) ~= 0 then
        expertise = loadout.expertise_oh;
    end
    return math_max(0,
        expertise
        +
        effects.raw.expertise
        +
        0.0025*effects.raw.expertise_rating_flat/(loadout.cr_scaling * cr_weights[CR_EXPERTISE]));
end

local function stats_hit(res_mitigation, attack_skill, attack_subclass, bid, comp, spell, loadout, effects, eval_flags)

    if bit_band(spell.flags, heal_or_absorb_flags) ~= 0 then
        return 0.0, 0, 0;
    end

    local hit_extra = effects.ability.hit[bid] or 0.0;

    if comp.school1 == schools.physical and
        bit_band(comp.flags, comp_flags.no_attack) == 0 then

        hit_extra = hit_extra + effects.raw.phys_hit;
        if effects.raw.wpn_delay_oh > 0 then
            hit_extra = hit_extra + effects.raw.phys_hit_dw;
            if bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0 and
                bit_band(comp.flags, comp_flags.applies_oh) ~= 0 then
                hit_extra = hit_extra + effects.raw.phys_hit_oh;
            end
        end
        if attack_subclass then
            for mask, v in pairs(effects.wpn_subclass.phys_hit) do
                if bit_band(mask, bit_lshift(1, attack_subclass)) ~= 0 then
                    hit_extra = hit_extra + v;
                end
            end
        end
        if bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0 then
            hit_extra = hit_extra +
                0.01*(loadout.ranged_hit_rating + effects.raw.ranged_hit_rating_flat)/
                    (loadout.cr_scaling * cr_weights[CR_HIT_RANGED]);
        else
            hit_extra = hit_extra +
                0.01*(loadout.melee_hit_rating + effects.raw.melee_hit_rating_flat)/
                    (loadout.cr_scaling * cr_weights[CR_HIT_MELEE]);
        end

        local miss = avoid_parts.miss(loadout, loadout.target_defense - attack_skill) +
            avoid_parts.dual_wield(bid, effects);
        miss = math_min(math_max(miss - hit_extra, 0.0), 1);

        if bit_band(comp.flags, comp_flags.always_hit) ~= 0 then
            miss = 0.0;
        end
        return miss, hit_extra, 0;
    else
        hit_extra = hit_extra +
            loadout.spell_dmg_hit_by_school[comp.school1] +
            effects.by_school.spell_hit[comp.school1] +
            0.01*(loadout.spell_hit_rating + effects.raw.spell_hit_rating_flat)/
                (loadout.cr_scaling * cr_weights[CR_HIT_SPELL]);

        local i = 2;
        while (comp[school_keys[i]]) do
            hit_extra = hit_extra + effects.by_school.spell_hit[comp[school_keys[i]]] -
            effects.by_school.spell_hit[schools.physical];
            i = i + 1;
        end

        local miss, new_res_mitigation = spell_miss_calc(hit_extra, res_mitigation, loadout, spell);
        miss = math_max(math_min(miss, 1.0), min_spell_miss);
        if bit_band(comp.flags, comp_flags.always_hit) ~= 0 then
            miss = 0.0;
        end
        if bit_band(comp.flags, unmitigated_comp_flags) ~= 0 then
            new_res_mitigation = 0.0;
        end
        return miss, hit_extra, new_res_mitigation;
    end
end

local function equipped_mask(effects, attack_subclass)
    local mask = (attack_subclass and bit_lshift(1, attack_subclass)) or 0;
    if effects.raw.can_block > 0 then
        mask = bit_bor(mask, bit_lshift(1, sc.shield_as_wpn_subclass_hack));
    end
    return mask;
end

local function caster_phys_mod(effects, attack_subclass)
    local mod = effects.mul.raw.phys_mod;
    local equipped = equipped_mask(effects, attack_subclass);
    for mask, v in pairs(effects.mul.wpn_subclass.phys_mod) do
        if bit_band(mask, equipped) ~= 0 then
            mod = mod * v;
        end
    end
    return mod;
end

local function stats_threat_mod(bid, comp, spell, effects)

    local threat_mod_flat = effects.ability.threat_flat[bid] or 0.0;
    local threat_mul = 1.0 + (effects.ability.threat[bid] or 0.0);

    if bit_band(spell.flags, heal_or_absorb_flags) == 0 then
        threat_mul = threat_mul * effects.mul.by_school.threat[comp.school1];
        local equipped = equipped_mask(effects, effects.raw.wpn_subclass_mh);
        for mask, v in pairs(effects.mul.wpn_subclass.threat) do
            if bit_band(mask, equipped) ~= 0 then
                threat_mul = threat_mul * v;
            end
        end
    end

    return threat_mod_flat, threat_mul - 1.0;
end

local function stats_avoidances(attack_skill, comp, spell, loadout, effects)
    if comp.school1 ~= schools.physical or
        bit_band(comp.flags, unavoidable_comp_flags) ~= 0 then
        return 0.0, 0.0, 0.0, 0.0, 0.0;
    end
    local block, block_amount, parry;
    if config.settings.loadout_behind_target or bit_band(spell.flags, spell_flags.behind_target) ~= 0 then
        block = 0.0;
        block_amount = 0.0;
        parry = 0.0;
    else
        block = math_min(0.05, 0.05 + (loadout.target_defense - attack_skill)*0.001);
        block_amount = loadout.target_block_value;
        parry = avoid_parts.parry(loadout);
    end
    local dodge = avoid_parts.dodge(loadout, loadout.target_defense - attack_skill);
    if bit_band(loadout.flags, loadout_flags.target_pvp) ~= 0 then
        block = 0.0;
        block_amount = 0.0;
    end
    if bit_band(comp.flags, comp_flags.applies_ranged) ~= 0 then
        dodge = 0.0;
        parry = 0.0;
    end

    local expertise_reduction = avoid_parts.expertise(comp, loadout, effects);

    dodge = dodge - expertise_reduction;
    if sc.mechanics.client_dodge_reduction then
        dodge = dodge - sc.mechanics.client_dodge_reduction(spell, effects);
    end
    parry = parry - expertise_reduction;

    return math_max(0.0, dodge),math_max(0.0, parry), math_max(0.0, block), block_amount;
end

local function creature_flat(effects, loadout, effect)
    local sum = 0;
    if loadout.target_creature_mask ~= 0 then
        for mask, v in pairs(effects.creature[effect]) do
            if bit_band(mask, loadout.target_creature_mask) ~= 0 then
                sum = sum + v;
            end
        end
    end
    return sum;
end

local function block_value(loadout, effects)
    if effects.raw.can_block <= 0 then
        return 0;
    end
    return math_max(0, loadout.block_value + effects.raw.block_value_flat);
end

-- the value a component with coef_attr or coef_block_value scales with
local function stats_scaling_value(comp, loadout, effects)
    if comp.coef_block_value then
        return block_value(loadout, effects);
    end
    return loadout.stats[comp.coef_attr] + effects.by_attr.stat_flat[comp.coef_attr];
end

local function stats_sp(sp_extra, bid, comp, spell, loadout, effects)

    local sp;

    if comp.coef_attr or comp.coef_block_value then
        return stats_scaling_value(comp, loadout, effects);
    end

    if bit_band(spell.flags, heal_or_absorb_flags) ~= 0 and
        bit_band(comp.flags, comp_flags.school_sp_scaling) == 0 then
        sp = loadout.healing_power + effects.raw.healing_power_flat;
    elseif comp.school1 == schools.physical or
        bit_band(comp.flags, comp_flags.magic_scaling_as_ap) ~= 0 then

        if bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0 then
            sp = loadout.rap + effects.raw.rap_flat + creature_flat(effects, loadout, "rap_flat");
        else
            sp = loadout.ap + effects.raw.ap_flat + creature_flat(effects, loadout, "ap_flat") + on_hit.extra_ap;
        end
    else
        if bid == auto_wand_spell_id then
            return 0;
        end

        local sp_school = loadout.spell_dmg_by_school[comp.school1] + effects.by_school.sp_dmg_flat[comp.school1];
        local i = 2;
        while (comp[school_keys[i]]) do
            sp_school = sp_school +
                (loadout.spell_dmg_by_school[comp[school_keys[i]]] - loadout.spell_dmg_by_school[schools.physical])
                +
                (effects.by_school.sp_dmg_flat[comp[school_keys[i]]] - effects.by_school.sp_dmg_flat[schools.physical]);
            i = i + 1;
        end
        sp = sp_school;
        if bit_band(spell.flags, heal_or_absorb_flags) == 0 then
            sp = sp + creature_flat(effects, loadout, "sp_dmg_flat");
        end
    end

    sp = sp + sp_extra + (effects.ability.sp_flat[bid] or 0);

    return sp;
end

local function stats_coef(stats, bid, comp, spell, loadout, effects, eval_flags)

    local combo_pts = stats.combo_pts;

    local coef, coef_max;
    if bid == auto_wand_spell_id or bit_band(comp.flags, comp_flags.no_coef) ~= 0 then
        coef = 0;
    elseif comp.coef_attr or comp.coef_block_value then
        coef = comp.coef;
    elseif comp.school1 == schools.physical or
        bit_band(comp.flags, comp_flags.magic_scaling_as_ap) ~= 0 then

        if comp.coef_ap_min then
            -- if this is present on components with applies mh/offhand/ranged
            -- then we want to force some ap coef instead of what would be determined by speed
            coef = comp.coef_ap_min;
            coef_max = comp.coef_ap_max;
        elseif effects.raw.wpn_delay_oh > 0 and
            bit_band(comp.flags, comp_flags.applies_oh) ~= 0 and
            bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0 then
            local speed;
            if bit_band(comp.flags, comp_flags.normalized_weapon) ~= 0 then
                speed = sc.wep_subclass_to_normalized_speed[effects.raw.wpn_subclass_oh] or 2.4;
            else
                speed = effects.raw.wpn_delay_oh;
            end
            if bit_band(comp.flags, comp_flags.full_oh) == 0 then
                coef = 0.5*(1.0 + effects.raw.offhand_mod)*dps_per_ap*speed;
            else
                coef = (1.0 + effects.raw.offhand_mod)*dps_per_ap*speed;
            end

            coef_max = coef;

            if bit_band(comp.flags, comp_flags.weapon_pct) ~= 0 then
                coef = coef*comp.min*stats.base_mod;
                coef_max = coef_max*comp.max*stats.base_mod;
            end

        elseif bit_band(comp.flags, comp_flags.applies_mh) ~= 0 then

            local speed;
            if loadout.shapeshift_no_weapon ~= 0 then
                -- shapeshifts with no weapon, base on sheet speed
                speed = loadout.swing_time_mh/effects.mul.raw.melee_haste;
            else
                if bit_band(comp.flags, comp_flags.normalized_weapon) ~= 0 then
                    speed = sc.wep_subclass_to_normalized_speed[effects.raw.wpn_subclass_mh] or 2.4;
                else
                    local _, _, wpn_delay = mh_weapon(loadout, effects);
                    speed = wpn_delay;
                end
            end

            coef = dps_per_ap*speed;
            coef_max = dps_per_ap*speed;

            if bit_band(comp.flags, comp_flags.weapon_pct) ~= 0 then
                coef = coef*comp.min*stats.base_mod;
                coef_max = coef_max*comp.max*stats.base_mod;
            end
        elseif bit_band(comp.flags, comp_flags.applies_ranged) ~= 0 then
            local speed;
            if bit_band(comp.flags, comp_flags.normalized_weapon) ~= 0 then
                speed = sc.wep_subclass_to_normalized_speed[effects.raw.wpn_subclass_ranged] or 2.8;
            elseif effects.raw.wpn_delay_ranged == 0 then
                speed = 2.0;
            else
                speed = effects.raw.wpn_delay_ranged;
            end
            coef = dps_per_ap*speed;
            coef_max = dps_per_ap*speed;

            if bit_band(comp.flags, comp_flags.weapon_pct) ~= 0 then
                coef = coef*comp.min*stats.base_mod;
                coef_max = coef_max*comp.max*stats.base_mod;
            end

        elseif bit_band(spell.flags, spell_flags.finishing_move_dmg) ~= 0 then

            local extra = (comp.per_cp_coef_ap or 0) * combo_pts;
            if comp.coef_ap_by_cp then
                extra = extra + comp.coef_ap_by_cp[combo_pts];
            end
            coef = (comp.coef_ap_min or 0) + extra;
            if comp.coef_ap_max then
                coef_max = comp.coef_ap_max + extra;
            end
        else
            coef = comp.coef_ap_min or 0;
            coef_max = comp.coef_ap_max;
        end
        if bit_band(comp.flags, comp_flags.coef_applied_to_avg_weapon_dmg) ~= 0 then

            -- special extra coef to be applied to weapon damage for e.g. periodic weapon damage effects
            coef = coef * comp.min;
            coef_max = coef_max * comp.max;
        end

    else
        coef = (comp.coef + (effects.ability.coef_mod_flat[bid] or 0.0))
            * (1.0 + (effects.ability.coef_mod[bid] or 0.0));
        coef = coef * caster_coef_multiplier(spell.lvl_req, spell.lvl_max, loadout.lvl, spell.flags);
    end
    return coef, coef_max or coef;
end

local function armor_dr_calc(armor, attacker_lvl)
    return math_max(0, math_min(0.75,
        armor/(armor + 400 + 85 * (attacker_lvl + 4.5*(math_max(0, attacker_lvl-59))))
    ));
end

local function stats_target_armor(attack_subclass, loadout, effects)
    local ignored = effects.by_school.target_res[schools.physical];
    if attack_subclass then
        for mask, v in pairs(effects.wpn_subclass.target_res) do
            if bit_band(mask, bit_lshift(1, attack_subclass)) ~= 0 then
                ignored = ignored + v;
            end
        end
    end
    return math_max(0, (loadout.target_armor + effects.by_school.target_res_flat[schools.physical]) * (1.0 + ignored));
end

local function stats_dr(armor, comp, loadout)

    local dr = 0.0;
    if comp.school1 ~= schools.physical and bit_band(comp.flags, comp_flags.periodic) ~= 0 then
        dr = 0.01*loadout.target_pvpres/(loadout.cr_scaling * cr_weights[combat_ratings.CR_RESILIENCE_CRIT_TAKEN]);

    elseif comp.school1 == schools.physical and bit_band(comp.flags, unmitigated_comp_flags) == 0 then
        dr = armor_dr_calc(armor, loadout.lvl);
    end

    return dr;
end

local function stats_spell_mod(dr, attack_subclass, bid, comp, spell, effects, stats)

    local effect_mod = stats.effect_mod;
    if bit_band(comp.flags, comp_flags.periodic) ~= 0 then
        --effect_mod = effect_mod + stats.effect_mod_ot;
        effect_mod = stats.effect_mod_ot;
    end
    local spell_mod;
    if bit_band(spell.flags, spell_flags.heal) ~= 0 then

        spell_mod =
            (stats.target_vuln_mod_mul * effects.mul.raw.vuln_heal)
            *
            effects.mul.raw.heal_mod
            *
            (effects.mul.ability.heal_mod[bid] or 1)
            *
            effect_mod;

    elseif bit_band(spell.flags, spell_flags.absorb) ~= 0 then

        spell_mod = stats.target_vuln_mod_mul * effect_mod;

    elseif comp.school1 == schools.physical then
        -- add phys mod that affects weapon subclasses
        local mod = caster_phys_mod(effects, attack_subclass) * effects.mul.raw.vuln_phys;
        if bit_band(comp.flags, comp_flags.bleed) ~= 0 then
            mod = mod * effects.mul.raw.vuln_bleed;
        end


        spell_mod =
            (1.0 - dr)
            *
            stats.target_vuln_mod_mul
            *
            stats.spell_dmg_mod_mul
            *
            mod
            *
            effect_mod;
    else

        local mod_mul = stats.spell_dmg_mod_mul * effects.mul.by_school.dmg_mod[comp.school1];
        local vuln_mul = stats.target_vuln_mod_mul * effects.mul.by_school.vuln_mod[comp.school1];
        local i = 2;
        while (comp[school_keys[i]]) do
            local s = comp[school_keys[i]];
            mod_mul = mod_mul *
                (1.0 + effects.mul.by_school.dmg_mod[s] - effects.mul.by_school.dmg_mod[schools.physical]);

            vuln_mul = vuln_mul *
                (1.0 + effects.mul.by_school.vuln_mod[s] - effects.mul.by_school.vuln_mod[schools.physical])
            i = i + 1;
        end

        -- wands and arcane shot etc use the ranged weapon, any other spell the main hand
        local equipped = equipped_mask(effects, attack_subclass or effects.raw.wpn_subclass_mh);
        for mask, v in pairs(effects.mul.wpn_subclass.spell_mod) do
            if bit_band(mask, equipped) ~= 0 then
                mod_mul = mod_mul * v;
            end
        end

        spell_mod =
            (1.0 - dr)
            *
            vuln_mul
            *
            mod_mul
            *
            effect_mod;
    end

    return spell_mod;
end

local function mh_swing_time(loadout, effects)
    if loadout.shapeshift_no_weapon ~= 0 then
        -- swing time from the game API, which already includes sheet rating
        local haste_mul_from_rating = 1.0 +
            0.01*effects.raw.melee_haste_rating_flat/(loadout.cr_scaling * cr_weights[CR_HASTE_MELEE]);
        return loadout.swing_time_mh / (effects.mul.raw.melee_haste_forced*haste_mul_from_rating);
    else
        -- not the API swing time; calculated from weapon speed
        local haste_mul_from_rating = 1.0 +
            0.01*(loadout.melee_haste_rating+effects.raw.melee_haste_rating_flat)/
                (loadout.cr_scaling * cr_weights[CR_HASTE_MELEE]);
        local _, _, mh_delay = mh_weapon(loadout, effects);
        return mh_delay /
            (effects.mul.raw.melee_haste*effects.mul.raw.melee_haste_forced*haste_mul_from_rating);
    end
end

local function oh_swing_time(loadout, effects)
    local haste_mul_from_rating = 1.0 +
        0.01*(loadout.melee_haste_rating+effects.raw.melee_haste_rating_flat)/
            (loadout.cr_scaling * cr_weights[CR_HASTE_MELEE]);
    return effects.raw.wpn_delay_oh /
        (effects.mul.raw.melee_haste*effects.mul.raw.melee_haste_forced*haste_mul_from_rating);
end

local function ranged_swing_time(loadout, effects)
    local haste_mul_from_rating = 1.0 +
        0.01*(loadout.ranged_haste_rating+effects.raw.ranged_haste_rating_flat)/
            (loadout.cr_scaling * cr_weights[CR_HASTE_RANGED]);
    local ranged_delay;
    if effects.raw.wpn_delay_ranged == 0 then
        ranged_delay = 2.0;
    else
        ranged_delay = effects.raw.wpn_delay_ranged;
    end
    return ranged_delay /
        (effects.mul.raw.ranged_haste*effects.mul.raw.ranged_haste_forced*haste_mul_from_rating);
end

-- chance that a main hand swing lands and procs a per swing component
local function per_swing_chance(periodic, loadout, effects, eval_flags)
    -- the attack's proc line applies landing and proc chance
    if bit_band(eval_flags, evaluation_flags.no_on_hit_procs) ~= 0 then
        return 1.0;
    end
    local attack = spells[auto_attack_spell_id];
    local skill, _, subclass = stats_attack_skill(attack.direct, attack, loadout, effects, eval_flags);
    local miss = stats_hit(0, skill, subclass, auto_attack_spell_id, attack.direct, attack, loadout, effects, eval_flags);
    local dodge, parry = stats_avoidances(skill, attack.direct, attack, loadout, effects);
    local chance = math_max(0.0, 1.0 - miss - dodge - parry);
    if periodic.ppm then
        local _, _, delay = mh_weapon(loadout, effects);
        chance = chance * math_min(1.0, periodic.ppm * delay / 60);
    end
    return chance;
end

-- Execution time of spell
local function stats_cast_time(stats, bid, comp, spell, loadout, effects, eval_flags)

    local gcd =
        (math_min(spell.gcd, gcd_max) + (effects.ability.gcd_flat[bid] or 0.0))
        *
        (1.0 + (effects.ability.gcd[bid] or 0.0));

    local cast_time;
    if bit_band(spell.flags, spell_flags.uses_attack_speed) ~= 0 then

        if effects.raw.wpn_delay_oh > 0 and
            bit_band(comp.flags, comp_flags.applies_oh) ~= 0 and
            bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0 then

            cast_time = oh_swing_time(loadout, effects);
        elseif bit_band(comp.flags, comp_flags.applies_mh) ~= 0 then
            cast_time = mh_swing_time(loadout, effects);
        elseif bit_band(comp.flags, comp_flags.applies_ranged) ~= 0 then
            cast_time = ranged_swing_time(loadout, effects);
        end
        return cast_time, cast_time;
    end

    local spell_haste_mul_from_rating = 1.0 +
        0.01*(loadout.spell_haste_rating+effects.raw.spell_haste_rating_flat)/
            (loadout.cr_scaling * cr_weights[CR_HASTE_SPELL]);

    if comp.school1 ~= schools.physical or bit_band(comp.flags, comp_flags.no_attack) ~= 0 then
        if haste_reduces_gcd then
            if gcd_uses_cast_haste then
                gcd = gcd/
                    (effects.mul.raw.cast_haste * (effects.mul.ability.cast_haste[bid] or 1) * spell_haste_mul_from_rating);
            else
                gcd = gcd/spell_haste_mul_from_rating;
            end
        end
        gcd = math_max(gcd_min, gcd);
    end

    if bit_band(spell.flags, spell_flags.instant) ~= 0 then
        cast_time = gcd;
    elseif bit_band(spell.flags, spell_flags.channel) ~= 0 then
        -- dur_ot already haste improved
        cast_time = stats.dur_ot;
    else

        cast_time =
            (1.0 + (effects.ability.cast_mod[bid] or 0.0))
            *
            (spell.cast_time + (effects.ability.cast_mod_flat[bid] or 0.0) + stats.extra_cast_time_flat)

        if comp.school1 ~= schools.physical or bit_band(comp.flags, comp_flags.no_attack) ~= 0 then
            cast_time = cast_time/
                (effects.mul.raw.cast_haste * (effects.mul.ability.cast_haste[bid] or 1) * spell_haste_mul_from_rating);
        end
    end

    if bit_band(spell.flags, spell_flags.channel) == 0 then

        if config.settings.general_average_proc_effects then
            cast_time = (1.0 - stats.becomes_instant_p) * cast_time +
                stats.becomes_instant_p * gcd;
        end
    elseif bit_band(spell.flags, spell_flags.binary) ~= 0 then
        -- channeled binary spells will either miss on the entire cast or fully hit
        -- thus expected cast time changes with hit chance with misses only taking up one gcd
        cast_time = cast_time * (1.0 - stats.miss_ot) + gcd * stats.miss_ot;
    end
    cast_time, gcd = client_class_cast_time(bid, spell, stats, cast_time, gcd, loadout, effects);

    local cast_time_nogcd = cast_time;
    cast_time = math_max(cast_time, gcd);

    return cast_time, cast_time_nogcd, gcd;
end

local function stats_cost(bid, spell, loadout, effects)

    -- not clear exactly how cost rounding is done
    local base_cost = spell.cost;
    if bit_band(spell.flags, spell_flags.base_mana_cost) ~= 0 then
        base_cost = math_floor(base_cost * loadout.base_mana);
    end

    local comp = spell.direct or spell.periodic;
    local school = comp and comp.school1 or spell.anyschool;

    local mod_flat =
        ((effects.ability.cost_mod_flat[bid] or 0.0) + (effects.by_school.cost_mod_flat[school] or 0.0))
        *
        sc.power_mod[spell.power_type];

    local cost =
        (base_cost + mod_flat)
        *
        (1.0 + (effects.ability.cost_mod[bid] or 0.0))
        *
        (effects.mul.ability.cost_mod[bid] or 1.0)
        *
        (1.0 + (effects.by_school.cost_mod[school] or 0.0));

    cost = math_max(0, math_floor(cost + 0.5));

    return cost, base_cost;
end

local function stats_avg_cost(cost, stats, bid, spell, loadout, effects)

    if config.settings.general_average_proc_effects then
        if stats.clearcast_on_crit_lookback_len == 0 then
            cost = cost * (1.0 - (stats.clearcast_p or 0.0));
        else
            cost = cost * (1.0 -
                (stats.clearcast_p or 0.0)
                *
                (1.0 - (1.0 - stats.crit)^stats.clearcast_on_crit_lookback_len)
            );
        end
    end

    if bit_band(spell.flags, spell_flags.uses_all_power) ~= 0 then
        cost = loadout.resources[spell.power_type];
    end
    -- Assemble refunds
    local resource_refund = 0.0;
    if bit_band(spell.flags, spell_flags.only_threat) == 0 then

        resource_refund = resource_refund +
            stats.resource_refund
            +
            stats.resource_refund_mul_crit * stats.crit
            +
            stats.resource_refund_mul_hit * stats.hit;

        if effects.ability.refund[bid] and effects.ability.refund[bid] ~= 0 then
            local refund = effects.ability.refund[bid];
            resource_refund = resource_refund + refund * est_coef_from_rank(spell);
        end
    end
    if bit_band(spell.flags, spell_flags.refund_on_miss) ~= 0 then
        -- unconfirmed, 80% back on a miss, dodge or parry (wowsims classic + tbc, cmangos), combo points stay
        local refunded = spell.power_type == powers.combopoints and 1.0 or 0.8;
        resource_refund = resource_refund + refunded*cost*(1.0 - stats.hit);
    elseif stats.refunded_on_fail then
        resource_refund = resource_refund + stats.refunded_on_fail*cost*(1.0 - stats.hit);
    end

    -- for the tooltip's refund note
    stats.cost_before_refund = cost;
    stats.cost_refund = resource_refund;
    stats.cost_lost_swing = nil;

    cost = cost - resource_refund;
    cost = math_max(cost, 0);

    return cost;
end

local attack_table =  {
    "miss",
    "dodge",
    "parry",
    "glance",
    "block",
    "crit",
};

-- attack table keys, [true] direct and [false] periodic
local attack_table_keys = {};
for _, is_direct in ipairs({true, false}) do
    local suffix = is_direct and "" or "_ot";
    local keys = {
        rolls = {},
        crit = "crit"..suffix,
        hit_normal = "hit_normal"..suffix,
        crit_excess = "crit_excess"..suffix,
    };
    for i, v in ipairs(attack_table) do
        keys.rolls[i] = v..suffix;
    end
    attack_table_keys[is_direct] = keys;
end

local function write_attack_table(stats, is_direct)

    local keys = attack_table_keys[is_direct];
    local p_sum = 0.0;
    local crit = stats[keys.crit];
    for _, key in ipairs(keys.rolls) do
        stats[key] = math_min(stats[key], 1.0 - p_sum);
        p_sum = p_sum + stats[key];
    end
    -- normal hit becomes remainder
    stats[keys.hit_normal] = 1.0 - p_sum;
    stats[keys.crit_excess] = crit - stats[keys.crit];
end

local add_on_hit_procs;

local function spell_stats_direct(stats, spell, loadout, effects, eval_flags)

    local bid = spell.base_id;

    local benefit_id = spell.beneficiary_id or bid;

    local direct = spell.direct;

    stats.attack_skill, stats.attack_skill_sheet, stats.attack_subclass = stats_attack_skill(direct, spell, loadout, effects, eval_flags);

    stats.crit = stats_crit(stats.extra_crit,
                            stats.attack_skill,
                            stats.attack_skill_sheet,
                            stats.attack_subclass,
                            benefit_id,
                            direct,
                            spell,
                            loadout,
                            effects);

    stats.crit_mod = stats_crit_mod(stats.attack_subclass, benefit_id, direct, spell, loadout, effects);

    stats.target_resi, stats.target_avg_resi = stats_res(direct, spell, loadout, effects);
    stats.miss, stats.extra_hit, stats.target_avg_resi = stats_hit(stats.target_avg_resi,
                                                                    stats.attack_skill,
                                                                    stats.attack_subclass,
                                                                    bid,
                                                                    direct,
                                                                    spell,
                                                                    loadout,
                                                                    effects,
                                                                    eval_flags);

    stats.threat_mod_flat, stats.threat_mod = stats_threat_mod(bid, direct, spell, effects);
    stats.glance, stats.glance_min, stats.glance_max = stats_glance(stats, bid, loadout);
    stats.dodge, stats.parry, stats.block, stats.block_amount = stats_avoidances(stats.attack_skill, direct, spell, loadout, effects);
    stats.spell_power = stats_sp(stats.extra_spell_power, benefit_id, direct, spell, loadout, effects);
    stats.coef, stats.coef_max = stats_coef(stats, benefit_id, direct, spell, loadout, effects, eval_flags);
    stats.target_armor = stats_target_armor(stats.attack_subclass, loadout, effects);
    stats.target_dr = stats_dr(stats.target_armor, direct, loadout);
    stats.spell_mod = stats_spell_mod(stats.target_dr, stats.attack_subclass, bid, direct, spell, effects, stats);

    write_attack_table(stats, true);
    -- hit used as probability to do any kind of damage, allowing procs of attack
    stats.hit = 1.0 - stats.miss - stats.dodge - stats.parry;
    if bid ~= auto_attack_spell_id then
        -- adjust to become a two roll table: if we roll a "hit",
        local crit = stats.crit + stats.crit_excess;
        stats.crit = stats.hit * crit;
        stats.hit_normal = stats.hit * (1.0 - crit);
        stats.crit_excess = 0;
    else
        if stats.glance ~= 0 then
            add_extra_effect(stats,
                             bit_bor(effect_flags.no_crit, effect_flags.glance, effect_flags.always_hits),
                             stats.glance,
                             L["Glance"],
                             0.5*(stats.glance_min+stats.glance_max)
                             );
        end
        if stats.block ~= 0 then
            add_extra_effect(stats,
                             bit_bor(effect_flags.no_crit, effect_flags.always_hits, effect_flags.add_flat,
                                effect_flags.blocked),
                             stats.block,
                             L["Block"],
                             -stats.block_amount
                             );
        end

    end
    if config.settings.general_on_hit_procs and
        bit_band(eval_flags, evaluation_flags.no_on_hit_procs) == 0 and
        direct.school1 == schools.physical and
        bit_band(direct.flags, comp_flags.no_attack) == 0 then

        add_on_hit_procs(stats, spell, loadout, effects, eval_flags);
    end


    local extra_jumps;
    if effects.ability.jumps_flat[bid] then
        extra_jumps = effects.ability.jumps_flat[bid];
        if bit_band(direct.flags, comp_flags.native_jumps) == 0 and
            extra_jumps ~= 0 then 

            extra_jumps = extra_jumps - 1;
        end
    else 
        extra_jumps = 0;
    end
    stats.direct_jumps = (direct.jumps or 0) + extra_jumps;
    stats.direct_jump_amp = (direct.jump_amp or 1.0) * (1.0 + (effects.ability.jump_amp[bid] or 0.0));
end

local function spell_stats_periodic(stats, spell, loadout, effects, eval_flags)

    local bid = spell.base_id;
    local benefit_id = spell.beneficiary_id or bid;
    local periodic = spell.periodic;

    stats.attack_skill_ot, stats.attack_skill_sheet_ot, stats.attack_subclass_ot = stats_attack_skill(periodic, spell, loadout, effects, eval_flags);

    stats.crit_ot = stats_crit(stats.extra_crit,
                               stats.attack_skill_ot,
                               stats.attack_skill_sheet_ot,
                               stats.attack_subclass_ot,
                               benefit_id,
                               periodic,
                               spell,
                               loadout,
                               effects);

    stats.crit_mod_ot = stats_crit_mod(stats.attack_subclass_ot, benefit_id, periodic, spell, loadout, effects);

    stats.target_resi_ot, stats.target_avg_resi_ot = stats_res(periodic, spell, loadout, effects);

    stats.miss_ot, stats.extra_hit_ot, stats.target_avg_resi_ot = stats_hit(stats.target_avg_resi_ot,
                                                                            stats.attack_skill_ot,
                                                                            stats.attack_subclass_ot,
                                                                            bid,
                                                                            periodic,
                                                                            spell,
                                                                            loadout,
                                                                            effects,
                                                                            eval_flags);

    stats.threat_mod_flat_ot, stats.threat_mod_ot = stats_threat_mod(bid, periodic, spell, effects);
    stats.glance_ot, stats.glance_min_ot, stats.glance_max_ot = stats_glance(stats, bid, loadout);

    stats.dodge_ot, stats.parry_ot, stats.block_ot, stats.block_amount_ot = stats_avoidances(stats.attack_skill_ot, periodic, spell, loadout, effects);
    stats.spell_power_ot = stats_sp(stats.extra_spell_power, benefit_id, periodic, spell, loadout, effects);
    stats.coef_ot, stats.coef_ot_max = stats_coef(stats, benefit_id, periodic, spell, loadout, effects, eval_flags);
    local target_armor_ot = stats_target_armor(stats.attack_subclass_ot, loadout, effects);
    if not spell.direct then
        stats.target_armor = target_armor_ot;
    end
    stats.target_dr_ot = stats_dr(target_armor_ot, periodic, loadout);
    stats.spell_mod_ot = stats_spell_mod(stats.target_dr_ot, stats.attack_subclass_ot, bid, periodic, spell, effects, stats);

    write_attack_table(stats, false);
    -- hit used as probability to do any kind of damage, allowing procs of attack
    stats.hit_ot = 1.0 - stats.miss_ot - stats.dodge_ot - stats.parry_ot;
    if bit_band(periodic.flags, comp_flags.per_swing) ~= 0 then
        stats.hit_ot = stats.hit_ot * per_swing_chance(periodic, loadout, effects, eval_flags);
    end
    if bid ~= auto_attack_spell_id then
        -- adjust to become a two roll table: if we roll a "hit",
        local crit = stats.crit_ot + stats.crit_excess_ot;
        stats.crit_ot = stats.hit_ot * crit;
        stats.hit_normal_ot = stats.hit_ot * (1.0 - crit);
        stats.crit_excess_ot = 0;
    end

    local extra_jumps;
    if effects.ability.jumps_flat[bid] then
        extra_jumps = effects.ability.jumps_flat[bid];
        if bit_band(periodic.flags, comp_flags.native_jumps) == 0 and
            extra_jumps ~= 0 then
            extra_jumps = extra_jumps - 1;
        end
    else
        extra_jumps = 0;
    end
    stats.periodic_jumps = (periodic.jumps or 0) + extra_jumps
    stats.periodic_jump_amp = (periodic.jump_amp or 1.0) * (1.0 + (effects.ability.jump_amp[bid] or 0.0));

    -- prematurely calculate final ot duration here so that channels can set cast_time to this
    -- before moving onto spell info calculation
    stats.dur_ot =
        (periodic.dur + (effects.ability.extra_dur_flat[bid] or 0.0))
        *
        (1.0 + (effects.ability.extra_dur[bid] or 0.0));

    if bit_band(spell.flags, finishing_move_flags) ~= 0 and
        periodic.per_cp_dur then

        stats.dur_ot = stats.dur_ot + periodic.per_cp_dur * stats.combo_pts;
    end
    stats.tick_time_ot =
        periodic.tick_time + (effects.ability.extra_tick_time_flat[bid] or 0.0);

    if bit_band(spell.flags, spell_flags.ot_haste_improved) ~= 0 then
        local haste_mul = 1.0 +
            0.01*(loadout.spell_haste_rating+effects.raw.spell_haste_rating_flat)/
                (loadout.cr_scaling * cr_weights[CR_HASTE_SPELL]);
        haste_mul = haste_mul * effects.mul.raw.cast_haste * (effects.mul.ability.cast_haste[bid] or 1);
        stats.dur_ot = stats.dur_ot/haste_mul;
        stats.tick_time_ot = stats.tick_time_ot/haste_mul;
    end

    if bit_band(periodic.flags, comp_flags.per_swing) ~= 0 then
        stats.tick_time_ot = mh_swing_time(loadout, effects);
        if periodic.coef_2h and sc.two_handed_wep_subclasses[effects.raw.wpn_subclass_mh] then
            stats.coef_ot = stats.coef_ot * periodic.coef_2h / periodic.coef;
            stats.coef_ot_max = stats.coef_ot_max * periodic.coef_2h / periodic.coef;
        end
    end
end


local stats_needing_both_components = {
    "hit",
    "hit_normal",
    "crit_mod",
    "crit",
    "miss",
    "target_avg_resi",
    "threat_mod",
    "threat_mod_flat",
    "target_dr",
};
local stats_needing_both_components_ot = {};
for i, v in ipairs(stats_needing_both_components) do
    stats_needing_both_components_ot[i] = v.."_ot";
end

local spell_stats_info;
local source_alias_view;

on_hit.eval_flags = bit_bor(evaluation_flags.assume_single_effect, evaluation_flags.fix_weapon_skill_to_level);

function on_hit.cache_of(hand, loadout, effects, flags)
    if effects ~= sc.loadouts.live_effects() then
        return nil;
    end
    local read_id = loadout_read_id();
    if on_hit.cache_read_id ~= read_id or on_hit.cache_loadout ~= loadout or on_hit.cache_flags ~= flags then
        for _, entries in pairs(on_hit.cache) do
            for k in pairs(entries) do
                entries[k] = nil;
            end
        end
        on_hit.cache_read_id = read_id;
        on_hit.cache_loadout = loadout;
        on_hit.cache_flags = flags;
    end
    return on_hit.cache[hand];
end

function on_hit.damage_entry(e, spell_id, loadout, effects, flags)
    local spell = sc.proc_spells[spell_id];
    local info, stats = on_hit.info, on_hit.stats;
    spell_stats_info(info, stats, spell, loadout, effects, bit_bor(flags, evaluation_flags.no_on_hit_procs), spell_id);
    e.none = not spell.direct or info.num_direct_effects == 0 or info.expected_direct_st == 0;
    if e.none then
        return;
    end
    local scale = 1.0 - stats.target_avg_resi;
    e.desc = spell_lname(spell_id) or "";
    e.school = spell.direct.school1;
    e.targets = info.expected_direct / info.expected_direct_st;
    e.jumps = stats.direct_jumps;
    e.jump_amp = stats.direct_jump_amp;
    e.min = info.min_noncrit_if_hit1 * scale;
    e.max = info.max_noncrit_if_hit1 * scale;
    e.crit_min = info.min_crit_if_hit1 * scale;
    e.crit_max = info.max_crit_if_hit1 * scale;
    e.hit_normal = info.hit_normal1;
    e.crit = info.crit1;
end

-- Windfury Weapon's hits are Attack under base id 0: the two roll table, no glance, no modifiers of Attack
function on_hit.extra_entry(e, proc, proc_id, hand, loadout, effects, flags)
    local attack = spells[auto_attack_spell_id];
    if proc.extra_special then
        if not on_hit.special_attack then
            on_hit.special_attack = {};
            for k, v in pairs(attack) do
                on_hit.special_attack[k] = v;
            end
            on_hit.special_attack.base_id = 0;
        end
        attack = on_hit.special_attack;
        attack.beneficiary_id = proc_id;
    end
    local ap = proc.ap or 0;
    if proc.ap_per_lvl then
        ap = ap + proc.ap_per_lvl * (math_max(proc.ap_lvl_min, math_min(loadout.lvl, proc.ap_lvl_max)) - proc.ap_lvl_min);
    end
    local hand_flag = (hand == "oh" and evaluation_flags.isolate_oh) or evaluation_flags.isolate_mh;
    local info, stats = on_hit.info, on_hit.stats;
    on_hit.extra_ap = ap * (1.0 + (effects.aura_pts[-1][proc_id] or 0.0) + (effects.aura_pts[0][proc_id] or 0.0));
    spell_stats_info(info, stats, attack, loadout, effects,
                     bit_bor(flags, evaluation_flags.no_on_hit_procs, hand_flag), auto_attack_spell_id);
    on_hit.extra_ap = 0;

    local name = spell_lname(proc_id) or "";
    e.landed = stats.hit;
    e.num_lines = info.num_direct_effects;
    e.lines = e.lines or {};
    for i = 1, info.num_direct_effects do
        local l = e.lines[i] or {};
        e.lines[i] = l;
        if i == 1 then
            l.desc = name;
        else
            l.desc = string.format("%s (%s)", name, info[indexed_keys.direct_description[i]] or "");
        end
        l.util = info[indexed_keys.direct_utilization[i]];
        l.hit_normal = info[indexed_keys.hit_normal[i]];
        l.crit = info[indexed_keys.crit[i]];
        l.min = info[indexed_keys.min_noncrit_if_hit[i]];
        l.max = info[indexed_keys.max_noncrit_if_hit[i]];
        l.crit_min = info[indexed_keys.min_crit_if_hit[i]];
        l.crit_max = info[indexed_keys.max_crit_if_hit[i]];
    end
end

on_hit.scratch = {};

function on_hit.per_swing_entry(e, spell_id, loadout, effects, flags)
    local spell = spells[spell_id];
    e.none = not spell or not spell.periodic;
    if e.none then
        return;
    end
    local info, stats = on_hit.info, on_hit.stats;
    spell_stats_info(info, stats, spell, loadout, effects, bit_bor(flags, evaluation_flags.no_on_hit_procs), spell_id);
    e.none = info.num_periodic_effects == 0 or info.ot_ticks1 == 0;
    if e.none then
        return;
    end
    -- periodic values are totals over all ticks
    local scale = (1.0 - stats.target_avg_resi_ot) / info.ot_ticks1;
    e.desc = spell_lname(spell_id) or "";
    e.school = spell.periodic.school1;
    e.targets = 1.0;
    e.jumps = 0;
    e.jump_amp = 1.0;
    e.min = info.ot_min_noncrit_if_hit1 * scale;
    e.max = info.ot_max_noncrit_if_hit1 * scale;
    e.crit_min = info.ot_min_crit_if_hit1 * scale;
    e.crit_max = info.ot_max_crit_if_hit1 * scale;
    e.hit_normal = info.ot_hit_normal1;
    e.crit = info.ot_crit1;
end

function on_hit.entry(cache, key, proc, proc_id, hand, loadout, effects, flags)
    local e = cache and cache[key];
    if e then
        return e;
    end
    if cache then
        e = {};
        cache[key] = e;
    else
        e = on_hit.scratch;
    end
    if proc.extra_attacks then
        on_hit.extra_entry(e, proc, proc_id, hand, loadout, effects, flags);
    elseif proc.per_swing then
        on_hit.per_swing_entry(e, proc_id, loadout, effects, flags);
    else
        on_hit.damage_entry(e, proc.spell, loadout, effects, flags);
    end
    return e;
end

on_hit.ctx = {};

-- with a cooldown p / (1 + k p), k the landed white swings within it
function on_hit.chance(proc, proc_id, count, is_any, ctx, effects)
    local p = proc.chance;
    if proc.chance_curve then
        p = 0.01 * sc.utils.curve_value(count, proc.chance_curve);
    end
    if p and proc.poison then
        local pts = talent_pts(effects, talent_idx.improved_poisons);
        if pts ~= 0 then
            p = p + 0.01 * dummy("improved_poisons_chance", pts);
        end
    end
    if not p then
        local ppm = proc.ppm;
        if proc.per_swing then
            local periodic = spells[proc_id] and spells[proc_id].periodic;
            ppm = periodic and periodic.ppm;
            if not ppm then
                p = 1.0;
            end
        end
        p = p or (ppm * ctx.wpn_speed / 60);
    end
    p = math_min(1.0, p);
    if proc.icd then
        local rate = (is_any and ctx.rate_any) or ctx.rate_hand;
        local k = math_max(0, math_ceil(proc.icd * rate) - 1) * ctx.landed;
        p = p / (1.0 + k * p);
    end
    return p;
end

-- pass 1 extra attacks first, their landed hits fire the damage procs of pass 2 too
function on_hit.pass(counts, is_any, pass, ctx, loadout, effects)
    local stats = ctx.stats;
    for id, n in pairs(counts) do
        local proc = n > 0 and sc.procs[id];
        if proc and
            bit_band(proc.triggers, ctx.trigger) ~= 0 and
            (pass == 1) == (proc.extra_attacks ~= nil) and
            (not proc.wpn_mask or (ctx.subclass and bit_band(proc.wpn_mask, bit_lshift(1, ctx.subclass)) ~= 0)) then

            local p = on_hit.chance(proc, id, n, is_any, ctx, effects);
            if pass == 1 then
                local hand = (proc.extra_special and ctx.hand) or "mh";
                local cache = (proc.extra_special and ctx.cache_hand) or ctx.cache_mh;
                local e = on_hit.entry(cache, id, proc, id, hand, loadout, effects, ctx.flags);
                local u = ctx.landed * p;
                for i = 1, e.num_lines do
                    local l = e.lines[i];
                    add_extra_effect_own(stats, u * l.util, l.desc, l.min, l.max, l.crit_min, l.crit_max,
                                         l.hit_normal, l.crit, schools.physical, 1.0, 0, 1.0,
                                         proc.extra_attacks, 0);
                end
                if proc.extra_special then
                    ctx.extra_special = ctx.extra_special + u * proc.extra_attacks * e.landed;
                else
                    ctx.extra_white = ctx.extra_white + u * proc.extra_attacks * e.landed;
                end
            else
                local e = on_hit.entry(ctx.cache_hand, id, proc, id, ctx.hand, loadout, effects, ctx.flags);
                if not e.none then
                    local events = 1.0;
                    if bit_band(proc.triggers, 1) ~= 0 and (is_any or ctx.hand == "mh") then
                        events = events + ctx.extra_white;
                    end
                    if bit_band(proc.triggers, 2) ~= 0 then
                        events = events + ctx.extra_special;
                    end
                    add_extra_effect_own(stats, ctx.landed * p * events,
                                         e.desc, e.min, e.max, e.crit_min, e.crit_max, e.hit_normal, e.crit,
                                         e.school, e.targets, e.jumps, e.jump_amp, 1, 0);
                end
            end
        end
    end
end

function on_hit.active(counts)
    for _, n in pairs(counts) do
        if n > 0 then
            return true;
        end
    end
    return false;
end

add_on_hit_procs = function(stats, spell, loadout, effects, eval_flags)
    local procs = effects.procs;
    local ctx = on_hit.ctx;
    local ranged = bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0;
    local hand = (ranged and "ranged") or (bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0 and "oh") or "mh";
    if not on_hit.active(procs.any) and not on_hit.active(procs[hand]) then
        return;
    end
    local auto = spell.base_id == auto_attack_spell_id or
        (ranged and bit_band(spell.flags, spell_flags.uses_attack_speed) ~= 0);
    ctx.hand = hand;
    if ranged then
        ctx.trigger = (auto and 4) or 8;
        ctx.wpn_speed = (effects.raw.wpn_delay_ranged ~= 0 and effects.raw.wpn_delay_ranged) or 2.0;
        ctx.rate_hand = 1.0 / ranged_swing_time(loadout, effects);
        ctx.rate_any = ctx.rate_hand;
    else
        ctx.trigger = (auto and 1) or 2;
        local rate_mh = 1.0 / mh_swing_time(loadout, effects);
        local rate_oh = (effects.raw.wpn_delay_oh > 0 and 1.0 / oh_swing_time(loadout, effects)) or 0;
        if hand == "oh" then
            ctx.wpn_speed = effects.raw.wpn_delay_oh;
            ctx.rate_hand = rate_oh;
        else
            local _, _, mh_delay = mh_weapon(loadout, effects);
            ctx.wpn_speed = mh_delay;
            ctx.rate_hand = rate_mh;
        end
        ctx.rate_any = rate_mh + rate_oh;
    end
    ctx.stats = stats;
    ctx.subclass = stats.attack_subclass;
    ctx.landed = stats.hit;
    ctx.flags = bit_band(eval_flags, on_hit.eval_flags);
    ctx.cache_hand = on_hit.cache_of(ctx.hand, loadout, effects, ctx.flags);
    ctx.cache_mh = on_hit.cache_of("mh", loadout, effects, ctx.flags);
    ctx.extra_white = 0;
    ctx.extra_special = 0;
    for pass = 1, 2 do
        on_hit.pass(procs.any, true, pass, ctx, loadout, effects);
        on_hit.pass(procs[ctx.hand], false, pass, ctx, loadout, effects);
    end
end

local function bear_crit_rage(loadout, effects)
    if class ~= classes.druid or loadout.shapeshift ~= 1 then
        return 0.0;
    end
    -- renamed on forever
    local pts = talent_pts(effects, talent_idx.primal_fury or talent_idx.blood_frenzy);
    if pts == 0 then
        return 0.0;
    end
    local chance = (sc.dummy_values.blood_frenzy_chance and 0.01 * dummy("blood_frenzy_chance", pts)) or 0.5 * pts;
    return chance * 0.1 * dummy("primal_fury_rage");
end

local class_stats_spell = (function()
    if class == classes.warrior then
        return function(anycomp, bid, stats, spell, loadout, effects, eval_flags)
            local pts = talent_pts(effects, talent_idx.deep_wounds);
            local direct = spell.direct;
            if pts ~= 0 and direct and direct.school1 == schools.physical and
                bit_band(direct.flags, comp_flags.no_attack) == 0 and
                bit_band(spell.flags, spell_flags.requires_ranged_slot) == 0 then
                local hand = (bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0 and "oh") or "mh";
                local raw = effects.raw;
                local dmg = 0.5 * (raw["wpn_min_"..hand] + raw["wpn_max_"..hand]);
                if sc.mechanics.deep_wounds_sheet_damage then
                    dmg = (dmg + (loadout.ap + raw.ap_flat) * dps_per_ap * raw["wpn_delay_"..hand]) *
                        caster_phys_mod(effects, raw["wpn_subclass_"..hand]);
                end
                add_extra_effect(stats,
                                 bit_bor(effect_flags.is_periodic, effect_flags.triggers_on_crit, effect_flags.use_flat),
                                 1.0,
                                 spell_lname(lookups.deep_wounds or sc.talent_ranks[talent_idx.deep_wounds][pts]),
                                 ((sc.dummy_values.deep_wounds_pct and 0.01 * dummy("deep_wounds_pct", pts)) or 0.2 * pts) * dmg,
                                 4,
                                 3);
            end
        end
    elseif class == classes.paladin then
        return function(anycomp, bid, stats, spell, loadout, effects)
        end
    elseif class == classes.hunter then
        return function(anycomp, bid, stats, spell, loadout, effects)
        end
    elseif class == classes.rogue then
        return function(anycomp, bid, stats, spell, loadout, effects)
            local pts = talent_pts(effects, talent_idx.relentless_strikes);
            if pts ~= 0 and bit_band(spell.flags, finishing_move_flags) ~= 0 then
                local chance = (sc.dummy_values.relentless_strikes_chance and 0.01 * dummy("relentless_strikes_chance", pts)) or 0.2;
                stats.resource_refund_mul_hit = stats.resource_refund_mul_hit +
                    math_min(1.0, chance * stats.combo_pts) * dummy("relentless_strikes_energy");
            end
        end
    elseif class == classes.priest then
        return function(anycomp, bid, stats, spell, loadout, effects, eval_flags)
            if bit_band(spell_flags.heal, spell.flags) ~= 0 then
                if bid == spids.greater_heal then
                    if num_set_pieces(effects, 525) >= 4 then
                        add_extra_effect(stats,
                                         bit_bor(effect_flags.triggers_on_crit, effect_flags.use_flat),
                                         1.0,
                                         L["Absorb"],
                                         500);
                    end
                    if num_set_pieces(effects, 211) >= 8 then
                        local renew5 = sc.rank_seqs[spids.renew][5];
                        spell_stats_info(secondary_info,
                                         secondary_stats,
                                         spells[renew5],
                                         loadout,
                                         effects,
                                         eval_flags,
                                         renew5);

                        add_extra_effect(stats,
                                         bit_bor(effect_flags.is_periodic, effect_flags.use_flat, effect_flags.no_crit),
                                         1.0,
                                         string.format("%s|cFFA9A9A9 %d|r:",
                                                       spell_lname(renew5),
                                                       spells[renew5].rank),
                                         secondary_info.ot_min_noncrit_if_hit1,
                                         secondary_info.ot_ticks1,
                                         secondary_info.ot_tick_time1);
                    end
                end
                if num_set_pieces(effects, 1812) >= 6 then
                    if bid == spids.circle_of_healing then
                        add_extra_effect(stats,
                            effect_flags.is_periodic,
                            1.0,
                            spell_lname(lookups.t2_priest_healer_6p),
                            0.01*dummy("t2_priest_healer_6p_pct"),
                            5,
                            3
                        );
                    elseif bid == spids.penance then
                        local lname = spell_lname(lookups.t2_priest_healer_6p);
                        local val = 0.01*dummy("t2_priest_healer_6p_pct");
                        add_extra_effect(stats, effect_flags.is_periodic, 1.0, lname, val, 5, 3 );
                        add_extra_effect(
                            stats,
                            bit_bor(effect_flags.base_on_periodic_effect, effect_flags.is_periodic),
                            1.0,
                            lname,
                            val,
                            5,
                            3
                        );
                    end
                end
            elseif bid == spids.mana_burn then
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * 0.5;
            end
        end
    elseif class == classes.shaman then
        return function(anycomp, bid, stats, spell, loadout, effects)
        end
    elseif class == classes.mage then
        return function(anycomp, bid, stats, spell, loadout, effects)
            if bit_band(spell.flags, heal_or_absorb_flags) == 0 then
                -- clearcast
                local pts = talent_pts(effects, talent_idx.arcane_concentration);
                if pts ~= 0 then
                    stats.clearcast_p = stats.clearcast_p + 0.02 * pts;
                end

                local pts = talent_pts(effects, talent_idx.master_of_elements);
                if pts ~= 0 and spell.direct and 
                    (spell.direct.school1 == schools.fire or spell.direct.school1 == schools.frost) then
                    -- master of elements
                    local mana_refund = pts * 0.1 * stats.original_base_cost;
                    stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + mana_refund;
                end

                -- ignite
                local pts = talent_pts(effects, talent_idx.ignite);
                if pts ~= 0 and spell.direct and spell.direct.school1 == schools.fire then
                    local ignite = (sc.dummy_values.ignite_pct and 0.01*dummy("ignite_pct", pts)) or pts*0.08;
                    local double_dip = 1.0;
                    if sc.mechanics.ignite_double_dips then
                        double_dip = stats.spell_dmg_mod_mul *
                            effects.mul.by_school.dmg_mod[schools.fire] *
                            effects.mul.by_school.vuln_mod[schools.fire];
                    end

                    add_extra_effect(
                        stats,
                        bit_bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod, effect_flags.is_periodic),
                        1.0,
                        L["Ignite"],
                        ignite * double_dip,
                        2,
                        2
                     );
                end
                if num_set_pieces(effects, 210) >= 8 and
                    (bid == spids.frostbolt or bid == spids.fireball or bid == spids.frostfire_bolt) then
                    stats.becomes_instant_p = stats.becomes_instant_p + 0.1;
                end
            end
        end
    elseif class == classes.warlock then
        return function(anycomp, bid, stats, spell, loadout, effects)

        end
    elseif class == classes.druid then
        return function(anycomp, bid, stats, spell, loadout, effects)

            if (bid == spids.healing_touch or bid == spids.nourish) then
                if num_set_pieces(effects, 521) >= 8 then
                    stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + 0.3 * stats.original_base_cost;
                end
                if num_set_pieces(effects, 1700) >= 4 then
                    stats.resource_refund = stats.resource_refund + 0.25 * 0.35 * stats.original_base_cost;
                end
            end
            if spell.power_type == powers.rage and spell.direct then
                stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + bear_crit_rage(loadout, effects);
            end
        end
    end
end)();

local function post_process_stats(comp, spell, stats, loadout, effects)

    if bit_band(comp.flags, comp_flags.heal_to_full) ~= 0 then
        comp.spell_mod = 1.0;
        comp.spell_mod_ot = 1.0;
        stats.effect_mod = 1.0;
        stats.effect_mod_ot = 1.0;
        stats.effect_mod_flat = 0.0;
        stats.effect_mod_ot_flat = 0.0;
        stats.base_mod = 1.0;
        stats.base_mod_ot = 1.0;
        stats.crit = 0.0;

        local amount = (1.0 - loadout.friendly_hp_perc) * loadout.friendly_hp_max;
        stats.base_mod_flat = amount;
        stats.base_mod_ot_flat = amount;
    end

    if spell.base_id == spids.shadow_bolt and config.settings.general_average_proc_effects then
        -- Averages out ISB effect uptime based on crit for expectation
        -- but hit values displayed use the full buff if present
        local isb_pts = talent_pts(effects, talent_idx.improved_shadow_bolt);
        if isb_pts ~= 0 then
            local isb_buff_val = nil;

            local isb = get_buff_by_lname(loadout, loadout.hostile_towards, lookups.isb_lname, false, false);
            if isb then
                isb_buff_val = sc.hostile_buffs[isb][1][sc.aura_idx_value];
            end

            local isb_uptime = 1.0 - (1.0 - stats.crit)^4;

            if isb_buff_val then

                stats.spell_mod = stats.spell_mod / (1.0 + isb_buff_val);

                stats.hit_inflation = stats.hit_inflation + (1.0 + isb_buff_val)/(1.0 + isb_pts*0.04*isb_uptime) - 1;
            else
                stats.hit_inflation = stats.hit_inflation / (1.0 + isb_pts*0.04*isb_uptime);
            end
            stats.spell_mod = stats.spell_mod * (1.0 + isb_pts*0.04*isb_uptime);
        end
    end
end

-- healing received on a unit from its friendly buffs, as apply_buffs applies them
local function heal_received(loadout, unit)
    local mul, flat = 1.0, 0.0;
    for id, buff in pairs(loadout.dynamic_buffs[unit]) do
        for _, aura in ipairs(sc.friendly_buffs[id] or {}) do
            if aura[sc.aura_idx_effect] == "vuln_heal" then
                mul = mul * (1.0 + aura[sc.aura_idx_value] * buff.count);
            elseif aura[sc.aura_idx_effect] == "healing_power_flat" then
                flat = flat + aura[sc.aura_idx_value] * buff.count;
            end
        end
    end
    return mul, flat;
end

local function stats_for_spell(stats, spell, loadout, effects, eval_flags)
    if not effects.finalized and __spellcoda_debug__ then
        print("CALLING STATS FOR SPELL WITHOUT FINALIZED EFFECTS");
    end

    if spell.damage_share_of then
        -- a share of the damage dealt: the damage spell's stats, scaled, with its own threat
        stats_for_spell(stats, spells[spell.damage_share_of], loadout, effects, eval_flags);
        if spell.direct then
            stats.spell_mod = stats.spell_mod * spell.damage_share;
            stats.threat_mod_flat, stats.threat_mod = stats_threat_mod(spell.base_id, spell.direct, spell, effects);
        end
        if spell.periodic then
            stats.spell_mod_ot = stats.spell_mod_ot * spell.damage_share;
            stats.threat_mod_flat_ot, stats.threat_mod_ot =
                stats_threat_mod(spell.base_id, spell.periodic, spell, effects);
        end
        return;
    end

    local anycomp = spell.direct or spell.periodic;
    eval_flags = eval_flags or 0;
    eval_flags = bit_bor(eval_flags, mandatory_flags_by_spell(anycomp));

    local bid = spell.base_id;
    -- benefit id may be different than base id in rare cases
    -- such as where hybrid spells' (holy shock) effect benefits 
    -- only on healing part which is not on base id
    local benefit_id = spell.beneficiary_id or bid;

    stats.num_special_crit_mod_tracked = 0;
    stats.num_extra_effects = 0;
    stats.num_periodic_effects = 0;
    stats.hit_inflation = 1.0; -- inflate hit value visually while not contributing to expectation
    stats.wpn_school = anycomp.school1;
    if bid == auto_wand_spell_id then
        anycomp.school1 = math_max(1, effects.raw.wpn_school_ranged);
    end

    stats.target_vuln_mod_mul = effects.mul.ability.vuln_mod[bid] or 1.0;
    if loadout.target_creature_mask ~= 0 then
        for mask, v in pairs(effects.mul.creature.dmg_mod) do
            if bit_band(mask, loadout.target_creature_mask) ~= 0 then
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * v;
            end
        end
    end

    stats.spell_dmg_mod_mul = 1.0;
    stats.effect_mod = 1.0 + (effects.ability.effect_mod[benefit_id] or 0.0);
    stats.effect_mod_ot = 1.0 + (effects.ability.effect_mod_ot[benefit_id] or 0.0);
    stats.tick_growth = nil;
    stats.effect_mod_flat = effects.ability.effect_mod_flat[benefit_id] or 0.0;
    stats.effect_mod_ot_flat = effects.ability.effect_mod_ot_flat[benefit_id] or 0.0;
    stats.base_mod = 1.0 + (effects.ability.base_mod[benefit_id] or 0.0);
    stats.base_mod_ot = 1.0 + (effects.ability.base_mod_ot[benefit_id] or 0.0);
    stats.base_mod_flat = effects.ability.base_mod_flat[benefit_id] or 0.0;
    stats.base_mod_ot_flat = effects.ability.base_mod_ot_flat[benefit_id] or 0.0;

    stats.extra_crit = 0.0;
    stats.extra_spell_power = 0.0;
    if bit_band(spell.flags, spell_flags.heals_caster) ~= 0 and loadout.friendly_towards ~= "player" then
        -- lands on the caster: the caster's healing received instead of the friendly unit's in effects
        local own_mul, own_flat = heal_received(loadout, "player");
        local _, friendly_flat = heal_received(loadout, loadout.friendly_towards);
        stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * own_mul / effects.mul.raw.vuln_heal;
        stats.extra_spell_power = own_flat - friendly_flat;
    end

    stats.target_armor = stats_target_armor(nil, loadout, effects);

    stats.cost_actual, stats.original_base_cost = stats_cost(bid, spell, loadout, effects);

    if bit_band(spell.flags, finishing_move_flags) ~= 0 then
        local combo_pts = bit_rshift(eval_flags, evaluation_flags.num_combo_points_bit_start);
        if combo_pts < 1 or combo_pts > 5 then
            combo_pts = loadout.resources[powers.combopoints];
        end
        stats.combo_pts = combo_pts;
    end

    -- generalized spell handling that may be applied
    stats.clearcast_p = 0.0;
    stats.becomes_instant_p = 0.0; -- spell is instant with probability
    stats.extra_cast_time_flat = 0.0;
    stats.resource_refund = 0.0;
    stats.resource_refund_mul_crit = 0.0; -- resource refunded to be multiplied by crit
    stats.resource_refund_mul_hit = 0.0; -- resource refunded to be multiplied by hit
    stats.refunded_on_fail = nil;
    -- resource refunded to be multiplied by pontentially modified spell cost and by hit

    stats.clearcast_on_crit_lookback_len = 0;

    if bit_band(anycomp.flags, comp_flags.jump_amp_as_per_extra_power) ~= 0 then
        stats.extra_power = math_max(loadout.resources[spell.power_type] - stats.cost_actual, 0);
        stats.effect_mod_flat = stats.effect_mod_flat + anycomp.jump_amp*stats.extra_power;
    else
        stats.extra_power = nil;
    end

    -- shared behavior
    class_stats_spell(anycomp, bid, stats, spell, loadout, effects, eval_flags);
    -- client specific behaviour injected
    client_class_stats_spell(anycomp, bid, stats, spell, loadout, effects, eval_flags);

    if spell.direct then
        spell_stats_direct(stats, spell, loadout, effects, eval_flags);

    else
        for _, v in ipairs(stats_needing_both_components) do
            stats[v] = nil;
        end
        stats.direct_jumps = nil;
    end
    if spell.periodic then
        spell_stats_periodic(stats, spell, loadout, effects, eval_flags);
    else
        for _, v in ipairs(stats_needing_both_components_ot) do
            stats[v] = nil;
        end
        stats.periodic_jumps = nil;
    end

    -- special things may need to be added at this final stage
    post_process_stats(anycomp, spell, stats, loadout, effects)

    -- Temporary workaround:
    -- Direct or OT counterpart may need to be defined for tooltips
    -- when secondary components are dynamically added like ignite
    for i = 1, #stats_needing_both_components do
        local v = stats_needing_both_components[i];
        local v_ot = stats_needing_both_components_ot[i];
        stats[v] = stats[v] or stats[v_ot];
        stats[v_ot] = stats[v_ot] or stats[v];
    end

    stats.cast_time, stats.cast_time_nogcd, stats.gcd =
        stats_cast_time(stats, bid, anycomp, spell, loadout, effects, eval_flags);

    stats.cost = stats_avg_cost(stats.cost_actual, stats, bid, spell, loadout, effects);

    if stats.cast_time == 0 then
        stats.cost_per_sec = math.huge;
    else
        stats.cost_per_sec = stats.cost / stats.cast_time;
    end
end

local function resolve_extra_spell_effects(info, stats, eval_flags)

    info.glance_index = -1;
    info.block_index = -1;
    for k = 1, stats.num_extra_effects do

        local flags = stats[indexed_keys.extra_effect_flags[k]];

        local hit_normal = stats.hit_normal;
        local hit_normal_ot = stats.hit_normal_ot;

        local crit_cap = 1.0;
        if bit_band(flags, effect_flags.no_crit) ~= 0 then
            crit_cap = 0.0;
            -- cant crit but effect needs to reclaim hit % from ignored crit %
            hit_normal = stats.hit_normal + stats.crit;
            hit_normal_ot = stats.hit_normal_ot + stats.crit_ot;
        end
        local hit_min = 0.0;
        if bit_band(flags, effect_flags.always_hits) ~= 0 then
            hit_min = 1.0;
        end

        local val = stats[indexed_keys.extra_effect_val[k]];
        local flat = 0;
        if bit_band(flags, flat_effect_flags) ~= 0 then
            flat = val;
            val = 1.0;
        end

        if bit_band(flags, effect_flags.own_stats) ~= 0 then
            info.num_direct_effects = info.num_direct_effects + 1;
            local i = info.num_direct_effects;

            info[indexed_keys.direct_flags[i]] = flags;
            info[indexed_keys.direct_description[i]] = stats[indexed_keys.extra_effect_desc[k]];
            info[indexed_keys.direct_utilization[i]] = stats[indexed_keys.extra_effect_util[k]];
            if bit_band(flags, effect_flags.scales_with_hit) ~= 0 then
                info[indexed_keys.direct_utilization[i]] = info[indexed_keys.direct_utilization[i]] * stats.hit;
            end
            info[indexed_keys.direct_count[i]] = stats[indexed_keys.extra_effect_count[k]];
            info[indexed_keys.hit_normal[i]] = stats[indexed_keys.extra_effect_hit[k]];
            info[indexed_keys.crit[i]] = stats[indexed_keys.extra_effect_crit[k]];
            info[indexed_keys.min_noncrit_if_hit[i]] = stats[indexed_keys.extra_effect_val[k]];
            info[indexed_keys.max_noncrit_if_hit[i]] = stats[indexed_keys.extra_effect_max[k]];
            info[indexed_keys.min_crit_if_hit[i]] = stats[indexed_keys.extra_effect_crit_min[k]];
            info[indexed_keys.max_crit_if_hit[i]] = stats[indexed_keys.extra_effect_crit_max[k]];
            info[indexed_keys.direct_school[i]] = stats[indexed_keys.extra_effect_school[k]];
            info[indexed_keys.direct_targets[i]] = stats[indexed_keys.extra_effect_targets[k]];
            info[indexed_keys.direct_jumps[i]] = stats[indexed_keys.extra_effect_jumps[k]];
            info[indexed_keys.direct_jump_amp[i]] = stats[indexed_keys.extra_effect_jump_amp[k]];
        elseif bit_band(flags, effect_flags.is_periodic) ~= 0 then
            info.num_periodic_effects = info.num_periodic_effects + 1;
            local i = info.num_periodic_effects;

            info[indexed_keys.ot_flags[i]] = flags;

            if bit_band(flags, effect_flags.base_on_periodic_effect) ~= 0 then
                info[indexed_keys.ot_hit_normal[i]] = math_max(hit_min, hit_normal_ot);
            else
                info[indexed_keys.ot_hit_normal[i]] = math_max(hit_min, hit_normal);
            end
            -- flat values never read the base component, which may not exist
            if bit_band(flags, effect_flags.use_flat) ~= 0 then
                local flat_crit = flat;
                if bit_band(flags, effect_flags.flat_crits) ~= 0 then
                    flat_crit = flat * stats.crit_mod;
                end
                info[indexed_keys.ot_min_noncrit_if_hit[i]] = flat;
                info[indexed_keys.ot_max_noncrit_if_hit[i]] = flat;
                info[indexed_keys.ot_min_crit_if_hit[i]] = flat_crit;
                info[indexed_keys.ot_max_crit_if_hit[i]] = flat_crit;
            elseif bit_band(flags, effect_flags.base_on_periodic_effect) ~= 0 then
                info[indexed_keys.ot_min_noncrit_if_hit[i]] = val * info.ot_min_noncrit_if_hit1;
                info[indexed_keys.ot_max_noncrit_if_hit[i]] = val * info.ot_max_noncrit_if_hit1;
                info[indexed_keys.ot_min_crit_if_hit[i]] = val * info.ot_min_crit_if_hit1;
                info[indexed_keys.ot_max_crit_if_hit[i]] = val * info.ot_max_crit_if_hit1;
            else
                info[indexed_keys.ot_min_noncrit_if_hit[i]] = val * info.min_noncrit_if_hit1;
                info[indexed_keys.ot_max_noncrit_if_hit[i]] = val * info.max_noncrit_if_hit1;
                info[indexed_keys.ot_min_crit_if_hit[i]] = val * info.min_crit_if_hit1;
                info[indexed_keys.ot_max_crit_if_hit[i]] = val * info.max_crit_if_hit1;
            end
            if bit_band(flags, effect_flags.shares_periodic_type) ~= 0 then
                info[indexed_keys.ot_ticks[i]] = info.ot_ticks1;
                info[indexed_keys.ot_tick_time[i]] = info.ot_tick_time1;
                info[indexed_keys.ot_dur[i]] = info.ot_dur1;
            else
                info[indexed_keys.ot_ticks[i]] = stats[indexed_keys.extra_effect_ticks[k]];
                info[indexed_keys.ot_tick_time[i]] = stats[indexed_keys.extra_effect_tick_time[k]];
                info[indexed_keys.ot_dur[i]] = stats[indexed_keys.extra_effect_ticks[k]] * stats[indexed_keys.extra_effect_tick_time[k]];
            end

            info[indexed_keys.ot_description[i]] = stats[indexed_keys.extra_effect_desc[k]];
            info[indexed_keys.ot_crit[i]] = math_min(stats.crit, crit_cap);
            info[indexed_keys.ot_utilization[i]] = stats[indexed_keys.extra_effect_util[k]];
            info[indexed_keys.ot_count[i]] = stats[indexed_keys.extra_effect_count[k]];
            if bit_band(flags, effect_flags.triggers_on_crit) ~= 0 then
                info[indexed_keys.ot_min_noncrit_if_hit[i]] = 0;
                info[indexed_keys.ot_max_noncrit_if_hit[i]] = 0;
            end
        else
            info.num_direct_effects = info.num_direct_effects + 1;
            local i = info.num_direct_effects;

            if bit_band(flags, effect_flags.glance) ~= 0 then
                info.glance_index = i;
            elseif bit_band(flags, effect_flags.blocked) ~= 0 then
                info.block_index = i;
            end
            info[indexed_keys.direct_school[i]] = nil;
            info[indexed_keys.direct_jumps[i]] = nil;
            info[indexed_keys.direct_flags[i]] = flags;
            info[indexed_keys.direct_description[i]] = stats[indexed_keys.extra_effect_desc[k]];
            info[indexed_keys.direct_utilization[i]] = stats[indexed_keys.extra_effect_util[k]];
            info[indexed_keys.direct_count[i]] = stats[indexed_keys.extra_effect_count[k]];

            info[indexed_keys.crit[i]] = math_min(stats.crit, crit_cap);

            if bit_band(flags, effect_flags.base_on_periodic_effect) ~= 0 then
                info[indexed_keys.hit_normal[i]] = math_max(hit_min, hit_normal_ot);
            else
                info[indexed_keys.hit_normal[i]] = math_max(hit_min, hit_normal);
            end
            if bit_band(flags, effect_flags.use_flat) ~= 0 then
                local flat_crit = flat;
                if bit_band(flags, effect_flags.flat_crits) ~= 0 then
                    flat_crit = flat * stats.crit_mod;
                end
                info[indexed_keys.min_noncrit_if_hit[i]] = flat;
                info[indexed_keys.max_noncrit_if_hit[i]] = flat;
                info[indexed_keys.min_crit_if_hit[i]] = flat_crit;
                info[indexed_keys.max_crit_if_hit[i]] = flat_crit;
            elseif bit_band(flags, effect_flags.base_on_periodic_effect) ~= 0 then
                info[indexed_keys.min_noncrit_if_hit[i]] = val * info.ot_min_noncrit_if_hit1;
                info[indexed_keys.max_noncrit_if_hit[i]] = val * info.ot_max_noncrit_if_hit1;
                info[indexed_keys.min_crit_if_hit[i]] = val * info.ot_min_crit_if_hit1;
                info[indexed_keys.max_crit_if_hit[i]] = val * info.ot_max_crit_if_hit1;
            else
                info[indexed_keys.min_noncrit_if_hit[i]] = math_max(0, val * info.min_noncrit_if_hit1 + flat);
                info[indexed_keys.max_noncrit_if_hit[i]] = math_max(0, val * info.max_noncrit_if_hit1 + flat);
                info[indexed_keys.min_crit_if_hit[i]] = math_max(0, val * info.min_crit_if_hit1 + flat);
                info[indexed_keys.max_crit_if_hit[i]] = math_max(0, val * info.max_crit_if_hit1 + flat);
            end
            if bit_band(flags, effect_flags.triggers_on_crit) ~= 0 then
                info[indexed_keys.min_noncrit_if_hit[i]] = 0;
                info[indexed_keys.max_noncrit_if_hit[i]] = 0;
            end
        end
    end

    local skipped_flags = 0;
    if bit_band(eval_flags, evaluation_flags.assume_single_effect) ~= 0 then
        skipped_flags = effect_flags.optimistic;
    end

    -- accumulate periodics 
    info.total_ot_min_noncrit_if_hit = 0;
    info.total_ot_max_noncrit_if_hit = 0;
    info.total_ot_min_crit_if_hit = 0;
    info.total_ot_max_crit_if_hit = 0;
    for i = 1, info.num_periodic_effects do
        local p                   = info[indexed_keys.ot_utilization[i]] * info[indexed_keys.ot_count[i]];
        if bit_band(info[indexed_keys.ot_flags[i]], skipped_flags) ~= 0 then
            p = 0;
        end
        info.total_ot_min_noncrit_if_hit = info.total_ot_min_noncrit_if_hit + p * info[indexed_keys.ot_min_noncrit_if_hit[i]];
        info.total_ot_max_noncrit_if_hit = info.total_ot_max_noncrit_if_hit + p * info[indexed_keys.ot_max_noncrit_if_hit[i]];
        if info[indexed_keys.ot_crit[i]] ~= 0 then
            info.total_ot_min_crit_if_hit    = info.total_ot_min_crit_if_hit    + p * info[indexed_keys.ot_min_crit_if_hit[i]];
            info.total_ot_max_crit_if_hit    = info.total_ot_max_crit_if_hit    + p * info[indexed_keys.ot_max_crit_if_hit[i]];
        end
    end

    -- accumulate directs
    info.total_min_noncrit_if_hit = 0;
    info.total_max_noncrit_if_hit = 0;
    info.total_min_crit_if_hit    = 0;
    info.total_max_crit_if_hit    = 0;
    for i = 1, info.num_direct_effects do
        local p                       = info[indexed_keys.direct_utilization[i]] * info[indexed_keys.direct_count[i]];
        if bit_band(info[indexed_keys.direct_flags[i]], skipped_flags) ~= 0 then
            p = 0;
        end
        info.total_min_noncrit_if_hit = info.total_min_noncrit_if_hit + p * info[indexed_keys.min_noncrit_if_hit[i]];
        info.total_max_noncrit_if_hit = info.total_max_noncrit_if_hit + p * info[indexed_keys.max_noncrit_if_hit[i]];
        if info[indexed_keys.crit[i]] ~= 0 then
            info.total_min_crit_if_hit    = info.total_min_crit_if_hit + p * info[indexed_keys.min_crit_if_hit[i]];
            info.total_max_crit_if_hit    = info.total_max_crit_if_hit + p * info[indexed_keys.max_crit_if_hit[i]];
        end
    end
end

local function add_expectation_direct_st(info, num_to_add)
    local added = info.expected_direct_st * num_to_add;
    info.expected_direct = info.expected_direct + added;
    info.expected = info.expected + added;

    local threat_added = info.threat_direct_st * num_to_add;
    info.threat_direct = info.threat_direct + threat_added;
    info.threat = info.threat + threat_added;
end

local function add_expectation_ot_st(info, num_to_add)
    local added = info.expected_ot_st * num_to_add;
    info.expected_ot = info.expected_ot + added;
    info.expected = info.expected + added;

    local threat_added = info.threat_ot_st * num_to_add;
    info.threat_ot = info.threat_ot + threat_added;
    info.threat = info.threat + threat_added;
end

local function direct_effect_expected(info, stats, i)
    local effect_expected = 0.5 * info[indexed_keys.direct_utilization[i]] *
        (info[indexed_keys.hit_normal[i]] *
            (info[indexed_keys.min_noncrit_if_hit[i]] + info[indexed_keys.max_noncrit_if_hit[i]])
        +
        info[indexed_keys.crit[i]] *
            (info[indexed_keys.min_crit_if_hit[i]] + info[indexed_keys.max_crit_if_hit[i]])
        );
    -- for two roll table where normal hits and crits can be blocked
    if bit_band(info[indexed_keys.direct_flags[i]], effect_flags.can_be_blocked) ~= 0 then
        effect_expected = math_max(0, effect_expected - stats.block * stats.block_amount);
    end
    return effect_expected;
end

local function calc_expectation(info, spell, stats, loadout, num_unbounded_targets)

    -- direct
    -- optimistic lines and the other targets of own stats lines go to the optimistic sums only,
    -- no_threat lines are left out of the threat; own stats lines have their resistance folded in already,
    -- the spell's is not applied to them (index 1 the spell's lines, 2 own stats lines)
    local direct_sum = {0, 0};
    local more_targets = {0, 0};
    local threat_more_targets = {0, 0};
    local no_threat_sum = {0, 0};
    for i = 1, info.num_direct_effects do

        local flags = info[indexed_keys.direct_flags[i]];
        local effect_expected = direct_effect_expected(info, stats, i) * info[indexed_keys.direct_count[i]];
        local own = bit_band(flags, effect_flags.own_stats) ~= 0;
        local k = own and 2 or 1;
        local more = 0;
        if bit_band(flags, effect_flags.optimistic) ~= 0 then
            more = effect_expected;
            if own then
                more = effect_expected * info[indexed_keys.direct_targets[i]];
            end
        else
            direct_sum[k] = direct_sum[k] + effect_expected;
            if bit_band(flags, effect_flags.no_threat) ~= 0 then
                no_threat_sum[k] = no_threat_sum[k] + effect_expected;
            end
            if own then
                more = effect_expected * (info[indexed_keys.direct_targets[i]] - 1.0);
            end
        end
        more_targets[k] = more_targets[k] + more;
        if bit_band(flags, effect_flags.no_threat) == 0 then
            threat_more_targets[k] = threat_more_targets[k] + more;
        end
    end
    local resisted = 1 - stats.target_avg_resi;
    local expected_direct_more_targets = more_targets[1] * resisted + more_targets[2];

    if info.num_direct_effects > 0 then
        --info.expected_direct_st = stats.hit * expected_direct_if_hit * (1 - stats.target_avg_resi);
        info.expected_direct_st = direct_sum[1] * resisted + direct_sum[2];
        info.expected_direct = info.expected_direct_st;

        local flat_threat = stats.threat_mod_flat;
        local threat_mod_of_expected = 1.0;
        if spell.direct then
            flat_threat = flat_threat + (spell.direct.threat_mod_flat or 0.0);
            threat_mod_of_expected = threat_mod_of_expected + (spell.direct.threat_mod or 0.0);
        end
        info.threat_direct_st = (1.0 + stats.threat_mod) *
            (((info.expected_direct_st - (no_threat_sum[1] * resisted + no_threat_sum[2])) * threat_mod_of_expected)
             + ((1.0 - stats.miss) * flat_threat));
        info.threat_direct = info.threat_direct_st;

        if spell.direct and bit_band(spell.direct.flags, comp_flags.unbounded_aoe) ~= 0 then
            info.expected_direct = info.expected_direct_st * num_unbounded_targets;

            info.threat_direct = info.threat_direct_st * num_unbounded_targets;
        end
        if expected_direct_more_targets ~= 0 then
            info.expected_direct = info.expected_direct + expected_direct_more_targets;
            local added_threat = threat_more_targets[1] * resisted + threat_more_targets[2];
            info.threat_direct = info.threat_direct + (1.0 + stats.threat_mod) * added_threat * threat_mod_of_expected;
        end
    else
        info.expected_direct_st = 0;
        info.expected_direct = 0;

        info.threat_direct_st = 0;
        info.threat_direct = 0;
    end

    -- over time
    local expected_ot_sum = 0;
    local expected_ot_optimistic = 0;
    local threat_ot_optimistic = 0;
    local no_threat_ot_sum = 0;
    for i = 1, info.num_periodic_effects do

        local flags = info[indexed_keys.ot_flags[i]];
        local effect_expected = 0.5 * info[indexed_keys.ot_utilization[i]] * info[indexed_keys.ot_count[i]] *
            (info[indexed_keys.ot_hit_normal[i]] *
                (info[indexed_keys.ot_min_noncrit_if_hit[i]] + info[indexed_keys.ot_max_noncrit_if_hit[i]])
            +
            info[indexed_keys.ot_crit[i]] *
                (info[indexed_keys.ot_min_crit_if_hit[i]] + info[indexed_keys.ot_max_crit_if_hit[i]])
            );
            if bit_band(flags, effect_flags.can_be_blocked) ~= 0 then
                effect_expected = effect_expected - stats.block_ot * stats.block_amount_ot;
            end

        if bit_band(flags, effect_flags.optimistic) ~= 0 then
            expected_ot_optimistic = expected_ot_optimistic + effect_expected;
            if bit_band(flags, effect_flags.no_threat) == 0 then
                threat_ot_optimistic = threat_ot_optimistic + effect_expected;
            end
        else
            expected_ot_sum = expected_ot_sum + effect_expected;
            if bit_band(flags, effect_flags.no_threat) ~= 0 then
                no_threat_ot_sum = no_threat_ot_sum + effect_expected;
            end
        end
    end

    if info.num_periodic_effects > 0 then
        info.expected_ot_st = expected_ot_sum * (1 - stats.target_avg_resi_ot);
        info.expected_ot = info.expected_ot_st;

        local flat_threat = stats.threat_mod_flat_ot;
        local threat_mod_of_expected = 1.0;
        if spell.periodic then
            flat_threat = (flat_threat + (spell.periodic.threat_mod_flat or 0.0)) * info.ot_ticks1;
            threat_mod_of_expected = threat_mod_of_expected + (spell.periodic.threat_mod or 0.0);
        end

        info.threat_ot_st = (1.0 + stats.threat_mod_ot) *
            (((info.expected_ot_st - no_threat_ot_sum * (1 - stats.target_avg_resi_ot)) * threat_mod_of_expected)
             + ((1.0 - stats.miss_ot) * flat_threat));
        info.threat_ot = info.threat_ot_st;

        if spell.periodic and bit_band(spell.periodic.flags, comp_flags.unbounded_aoe) ~= 0 then
            info.expected_ot = info.expected_ot_st * num_unbounded_targets;
            info.threat_ot = info.threat_ot_st * num_unbounded_targets;
        end
        if expected_ot_optimistic ~= 0 then
            info.expected_ot = info.expected_ot + expected_ot_optimistic * (1 - stats.target_avg_resi_ot);
            local added_threat = threat_ot_optimistic * (1 - stats.target_avg_resi_ot);
            info.threat_ot = info.threat_ot + (1.0 + stats.threat_mod_ot) * added_threat * threat_mod_of_expected;
        end
    else
        info.expected_ot_st = 0;
        info.expected_ot = 0;

        info.threat_ot_st = 0;
        info.threat_ot = 0;
    end

    -- combine
    info.expected_st = info.expected_direct_st + info.expected_ot_st
    info.expected = info.expected_direct + info.expected_ot

    info.threat_st = info.threat_direct_st + info.threat_ot_st
    info.threat = info.threat_direct + info.threat_ot
end

local function direct_info(info, spell, loadout, stats, effects, eval_flags)
    local direct = spell.direct;
    local clvl = loadout.lvl;

    local base_min = direct.min;
    local base_max = direct.max;

    if direct.per_lvl_sq == 0 then
        local lvl_diff_applicable = math_max(0,
            math_min(clvl - spell.lvl_req, spell.lvl_max - spell.lvl_req));
        base_min = base_min + direct.per_lvl * lvl_diff_applicable;
        base_max = base_max + direct.per_lvl * lvl_diff_applicable;
    else
        local added_effect = direct.per_lvl * clvl + direct.per_lvl_sq * clvl * clvl;
        base_min = direct.min * (direct.base_min + added_effect);
        base_max = direct.max * (direct.base_max + added_effect);
    end

    local base_mod_mul = stats.base_mod;
    local base_mod_flat = stats.base_mod_flat;

    local extra_flat = effects.raw.phys_dmg_flat;
    if direct.school1 == schools.physical then
        if stats.attack_subclass then
            for mask, v in pairs(effects.wpn_subclass.phys_dmg_flat) do
                if bit_band(mask, bit_lshift(1, stats.attack_subclass)) ~= 0 then
                    extra_flat = extra_flat + v;
                end
            end
        end
    end

    if bit_band(direct.flags, comp_flags.weapon_pct) ~= 0 then
        -- base effect affecting % of weapon damage mod
        base_min = base_mod_mul*(base_min + 0.01*base_mod_flat);
        base_max = base_mod_mul*(base_max + 0.01*base_mod_flat);
        base_mod_mul = 1;
        base_mod_flat = 0;
        -- if this branch is not taken, base mod will affect the additional flat damage from spell instead
    end
    local flat_min = direct.base_min;
    local flat_max = direct.base_max;
    if direct.base_per_lvl then
        local flat_lvl = direct.base_per_lvl * clvl + direct.base_per_lvl_sq * clvl * clvl;
        flat_min = flat_min + flat_lvl;
        flat_max = flat_max + flat_lvl;
    end

    if effects.raw.wpn_delay_oh > 0 and
        bit_band(direct.flags, comp_flags.applies_oh) ~= 0 and
        bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0 then

        local mod_oh;
        if bit_band(direct.flags, comp_flags.full_oh) == 0 then
            mod_oh = 0.5*(1.0 + effects.raw.offhand_mod);
        else
            mod_oh = 1.0 + effects.raw.offhand_mod;
        end

        base_min = (base_mod_mul*(flat_min + base_mod_flat) + effects.raw.wpn_min_oh*mod_oh) * base_min;
        base_max = (base_mod_mul*(flat_max + base_mod_flat) + effects.raw.wpn_max_oh*mod_oh) * base_max;

        base_mod_mul = 1;
        base_mod_flat = 0;

    elseif bit_band(direct.flags, comp_flags.applies_mh) ~= 0 then
        -- Not sure about cat/bear form base damage, reverse engineer from sheet dmg
        if loadout.shapeshift_no_weapon ~= 0 then
            local ap_reduce_min = loadout.ap*stats.coef/base_min;
            local ap_reduce_max = loadout.ap*stats.coef_max/base_max;
            local m1_min_base = (loadout.attack_min_mh/loadout.attack_mod) - ap_reduce_min;
            local m1_max_base = (loadout.attack_max_mh/loadout.attack_mod) - ap_reduce_max;

            base_min = (base_mod_mul*(flat_min + base_mod_flat) + m1_min_base) * base_min;
            base_max = (base_mod_mul*(flat_max + base_mod_flat) + m1_max_base) * base_max;
        else
            local wpn_min, wpn_max = mh_weapon(loadout, effects);
            base_min = (base_mod_mul*(flat_min + base_mod_flat) + wpn_min) * base_min;
            base_max = (base_mod_mul*(flat_max + base_mod_flat) + wpn_max) * base_max;
        end

        base_mod_mul = 1;
        base_mod_flat = 0;

    elseif bit_band(direct.flags, comp_flags.applies_ranged) ~= 0 then
        local ammo_flat = effects.raw.ammo_dps * effects.raw.wpn_delay_ranged;
        if bit_band(direct.flags, comp_flags.base_weapon_dmg) ~= 0 then
            ammo_flat = 0;
        end

        base_min = (base_mod_mul*(flat_min + base_mod_flat) + effects.raw.wpn_min_ranged + ammo_flat) * base_min;
        base_max = (base_mod_mul*(flat_max + base_mod_flat) + effects.raw.wpn_max_ranged + ammo_flat) * base_max;

        base_mod_mul = 1;
        base_mod_flat = 0;
    else
        -- not a weapon damage based spell
        extra_flat = 0;
    end

    if bit_band(spell.flags, spell_flags.finishing_move_dmg) ~= 0 then
        -- finishing moves may or may not be weapon based
        base_min = base_min + direct.per_resource * stats.combo_pts;
        base_max = base_max + direct.per_resource * stats.combo_pts;
    end

    -- base_min/max is now the effect without any coefficient applied whatsoever

    info.base_min = base_min;
    info.base_max = base_max;

    info.min_noncrit_if_hit_base1 =
        (base_mod_mul * (base_min + base_mod_flat) + (stats.effect_mod_flat + extra_flat)) * stats.spell_mod;
    info.max_noncrit_if_hit_base1 =
        (base_mod_mul * (base_max + base_mod_flat) + (stats.effect_mod_flat + extra_flat)) * stats.spell_mod;
    info.min_noncrit_if_hit1 =
        info.min_noncrit_if_hit_base1 + (stats.spell_power * stats.coef) * stats.spell_mod;
    info.max_noncrit_if_hit1 =
        info.max_noncrit_if_hit_base1 + (stats.spell_power * stats.coef_max) * stats.spell_mod;

    info.min_crit_if_hit1 = info.min_noncrit_if_hit1 * stats.crit_mod;
    info.max_crit_if_hit1 = info.max_noncrit_if_hit1 * stats.crit_mod;

    -- needed to fit generalized template for expectation
    info.crit1 = stats.crit;
    info.hit_normal1 = stats.hit_normal;
    info.direct_flags1 = 0;
    if spell.base_id ~= auto_attack_spell_id then
        info.direct_flags1 = bit_bor(info.direct_flags1, effect_flags.can_be_blocked);
    end
    info.direct_utilization1 = 1.0;
    info.direct_count1 = 1;

    info.num_direct_effects = info.num_direct_effects + 1;
end

local function periodic_info(info, spell, loadout, stats, effects, eval_flags)
    local periodic = spell.periodic;
    local clvl = loadout.lvl;

    local base_tick_min = periodic.min;
    local base_tick_max = periodic.max;

    if periodic.per_lvl_sq == 0 then
        local lvl_diff_applicable = math_max(0,
            math_min(clvl - spell.lvl_req, spell.lvl_max - spell.lvl_req));
        base_tick_min = base_tick_min + periodic.per_lvl * lvl_diff_applicable;
        base_tick_max = base_tick_max + periodic.per_lvl * lvl_diff_applicable;

    else
        local added_effect = periodic.per_lvl * clvl + periodic.per_lvl_sq * clvl * clvl;
        base_tick_min = periodic.min * (periodic.base_min + added_effect);
        base_tick_max = periodic.max * (periodic.base_max + added_effect);
    end

    info.ot_dur1 = stats.dur_ot;
    info.ot_tick_time1 = stats.tick_time_ot;

    local base_mod_ot_mul = stats.base_mod_ot;
    local base_mod_ot_flat = stats.base_mod_ot_flat;

    -- Can treat periodic effects as weapon based spells
    if effects.raw.wpn_delay_oh > 0 and
        bit_band(periodic.flags, comp_flags.applies_oh) ~= 0 and
        bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0 then

        local mod_oh;
        if bit_band(periodic.flags, comp_flags.full_oh) == 0 then
            mod_oh = 0.5*(1.0 + effects.raw.offhand_mod);
        else
            mod_oh = 1.0 + effects.raw.offhand_mod;
        end

        base_tick_min =
            (base_mod_ot_mul*(periodic.base_min + base_mod_ot_flat) + effects.raw.wpn_min_oh*mod_oh)
            *
            base_tick_min;
        base_tick_max =
            (base_mod_ot_mul*(periodic.base_max + base_mod_ot_flat) + effects.raw.wpn_max_oh*mod_oh)
            *
            base_tick_max;

        base_mod_ot_mul = 1;
        base_mod_ot_flat = 0;

    elseif bit_band(periodic.flags, comp_flags.applies_mh) ~= 0 then
        -- Not sure about cat/bear form base damage, reverse engineer from sheet dmg
        if bit_band(periodic.flags, comp_flags.coef_applied_to_avg_weapon_dmg) ~= 0 then
            -- special behaviour, used by rend in tbc
            local weapon_base_avg = 0.5*(effects.raw.wpn_min_mh + effects.raw.wpn_max_mh);
            -- base_tick_min/max in this case is the special coef multiplier
            base_tick_min =
                base_mod_ot_mul*(periodic.base_min + base_mod_ot_flat)
                +
                (weapon_base_avg * base_tick_min);
            base_tick_max =
                base_mod_ot_mul*(periodic.base_max + base_mod_ot_flat)
                +
                (weapon_base_avg * base_tick_max);

        elseif loadout.shapeshift_no_weapon ~= 0 then
            local ap_reduce_min = loadout.ap*stats.coef_ot/base_tick_min;
            local ap_reduce_max = loadout.ap*stats.coef_ot_max/base_tick_max;
            local m1_min_base = (loadout.attack_min_mh/loadout.attack_mod) - ap_reduce_min;
            local m1_max_base = (loadout.attack_max_mh/loadout.attack_mod) - ap_reduce_max;

            base_tick_min =
                (base_mod_ot_mul*(periodic.base_min + base_mod_ot_flat) + m1_min_base)
                *
                base_tick_min;
            base_tick_max =
                (base_mod_ot_mul*(periodic.base_max + base_mod_ot_flat)+m1_max_base)
                *
                base_tick_max;
        else
            local wpn_min, wpn_max, wpn_delay = mh_weapon(loadout, effects);
            if bit_band(periodic.flags, comp_flags.per_swing) ~= 0 and periodic.school1 ~= schools.physical then
                local ap_dmg = (loadout.ap + effects.raw.ap_flat + creature_flat(effects, loadout, "ap_flat")) *
                    dps_per_ap * wpn_delay;
                wpn_min = wpn_min + ap_dmg;
                wpn_max = wpn_max + ap_dmg;
            end
            base_tick_min =
                (base_mod_ot_mul*(periodic.base_min + base_mod_ot_flat) + wpn_min)
                *
                base_tick_min;
            base_tick_max =
                (base_mod_ot_mul*(periodic.base_max + base_mod_ot_flat) + wpn_max)
                *
                base_tick_max;
        end

        base_mod_ot_mul = 1;
        base_mod_ot_flat = 0;

    elseif bit_band(periodic.flags, comp_flags.applies_ranged) ~= 0 then
        local ammo_flat = effects.raw.ammo_dps * effects.raw.wpn_delay_ranged;
        if bit_band(periodic.flags, comp_flags.base_weapon_dmg) ~= 0 then
            ammo_flat = 0;
        end
        base_tick_min =
            (base_mod_ot_mul*(periodic.base_min + base_mod_ot_flat) + effects.raw.wpn_min_ranged + ammo_flat)
            *
            base_tick_min;
        base_tick_max =
            (base_mod_ot_mul*(periodic.base_max + base_mod_ot_flat) + effects.raw.wpn_max_ranged + ammo_flat)
            *
            base_tick_max;

        base_mod_ot_mul = 1;
        base_mod_ot_flat = 0;
    end

    if bit_band(periodic.flags, comp_flags.per_wpn_speed) ~= 0 then
        local _, _, wpn_delay = mh_weapon(loadout, effects);
        base_tick_min = base_tick_min * wpn_delay;
        base_tick_max = base_tick_max * wpn_delay;
    end

    if bit_band(spell.flags, spell_flags.finishing_move_dmg) ~= 0 then
        base_tick_min = base_tick_min + periodic.per_resource * stats.combo_pts;
        base_tick_max = base_tick_max + periodic.per_resource * stats.combo_pts;
    end
    if bit_band(spell.flags, finishing_move_flags) ~= 0 and not periodic.per_cp_dur then
        -- finishing move with assigned periodic.per_cp_dur has already been added,
        -- this is the other case
        info.ot_dur1 = info.ot_dur1 + info.ot_tick_time1 * stats.combo_pts;
    end

    info.ot_ticks1 = info.ot_dur1 / info.ot_tick_time1;
    info.longest_ot_duration = info.ot_dur1;

    -- ot_base_min/max is now the effect without any coefficient applied whatsoever
    info.ot_base_min = base_tick_min;
    info.ot_base_max = base_tick_max;

    local mod = info.ot_ticks1 * stats.spell_mod_ot;

    info.ot_min_noncrit_if_hit_base1 =
        (base_mod_ot_mul * (base_tick_min + base_mod_ot_flat) + stats.effect_mod_ot_flat) * mod;
    info.ot_max_noncrit_if_hit_base1 =
        (base_mod_ot_mul * (base_tick_max + base_mod_ot_flat) + stats.effect_mod_ot_flat) * mod;

    info.ot_min_noncrit_if_hit1 = info.ot_min_noncrit_if_hit_base1 + (stats.coef_ot * stats.spell_power_ot) * mod;
    info.ot_max_noncrit_if_hit1 = info.ot_max_noncrit_if_hit_base1 + (stats.coef_ot_max * stats.spell_power_ot) * mod;

    info.ot_min_crit_if_hit1 = info.ot_min_noncrit_if_hit1 * stats.crit_mod_ot;
    info.ot_max_crit_if_hit1 = info.ot_max_noncrit_if_hit1 * stats.crit_mod_ot;

    -- needed to fit generalized template for expectation
    info.ot_crit1 = stats.crit_ot;
    info.ot_hit_normal1 = stats.hit_normal_ot;
    info.ot_flags1 = 0;
    info.ot_utilization1 = 1.0;
    info.ot_count1 = 1;
    info.ot_flags1 = bit_bor(info.ot_flags1, effect_flags.can_be_blocked);

    info.num_periodic_effects = info.num_periodic_effects + 1;
end

local expectation_variations = {
    "expected", "expected_st", "expected_ot", "expected_ot_st", "expected_direct", "expected_direct_st", "threat", "threat_st", "threat_ot", "threat_ot_st", "threat_direct", "threat_direct_st", "expected_optimistic"
};

local function spell_info(info, spell, stats, loadout, effects, eval_flags, spell_id)

    if not effects.finalized and __spellcoda_debug__ then
        print("CALLING SPELL INFO FOR SPELL WITHOUT FINALIZED EFFECTS");
    end
    local anycomp = spell.direct or spell.periodic;

    eval_flags = eval_flags or 0;

    eval_flags = bit_bor(eval_flags, mandatory_flags_by_spell(anycomp));

    info.num_periodic_effects = 0;
    info.num_direct_effects = 0;

    if spell.direct then
        direct_info(info, spell, loadout, stats, effects, eval_flags);
    end
    if spell.periodic then
        periodic_info(info, spell, loadout, stats, effects, eval_flags);
    end

    local num_unbounded_targets = config.settings.loadout_unbounded_aoe_targets;

    resolve_extra_spell_effects(info, stats, eval_flags);

    calc_expectation(info, spell, stats, loadout, num_unbounded_targets);

    if stats.direct_jumps then
        if (stats.direct_jump_amp ~= 1.0) then
            local jmp_sum = 0;
            for i = 1, stats.direct_jumps do
                local jmp_effect = 1;
                for _ = 1, i do
                    jmp_effect = jmp_effect * stats.direct_jump_amp;
                end
                jmp_sum = jmp_sum + jmp_effect;
            end
            add_expectation_direct_st(info, jmp_sum);
        else
            add_expectation_direct_st(info, stats.direct_jumps);
        end
    end
    if stats.periodic_jumps then
        if (stats.periodic_jump_amp ~= 1.0) then
            local jmp_sum = 0;
            for i = 1, stats.periodic_jumps do
                local jmp_effect = 1;
                for _ = 1, i do
                    jmp_effect = jmp_effect * stats.periodic_jump_amp;
                end
                jmp_sum = jmp_sum + jmp_effect;
            end
            add_expectation_ot_st(info, jmp_sum);
        else
            add_expectation_ot_st(info, stats.periodic_jumps);
        end
    end
    -- shared behaviour
    if special_abilities[spell.base_id] then
        special_abilities[spell.base_id](spell, info, loadout, stats, effects);
    end
    -- client specific behaviour injected
    if client_special_abilities[spell.base_id] then
        client_special_abilities[spell.base_id](spell, info, loadout, stats, effects);
    end

    if bit_band(eval_flags, evaluation_flags.isolate_periodic) ~= 0 then
        info.expected_st = info.expected_st - info.expected_direct_st;
        info.expected = info.expected - info.expected_direct;
        info.expected_direct_st = 0;
        info.expected_direct = 0;

        info.threat_st = info.threat_st - info.threat_direct_st;
        info.threat = info.threat - info.threat_direct;
        info.threat_direct_st = 0;
        info.threat_direct = 0;

    end
    if bit_band(eval_flags, evaluation_flags.isolate_direct) ~= 0 then
        info.expected_st = info.expected_st - info.expected_ot_st;
        info.expected = info.expected - info.expected_ot;
        info.expected_ot_st = 0;
        info.expected_ot = 0;

        info.threat_st = info.threat_st - info.threat_ot_st;
        info.threat = info.threat - info.threat_ot;
        info.threat_ot_st = 0;
        info.threat_ot = 0;
    end

    -- kept apart from expected, which single effect mode lowers, so the ratio holds after the hands are combined
    info.expected_optimistic = math_max(info.expected, info.expected_st);
    if info.expected < info.expected_st or
        bit_band(eval_flags, evaluation_flags.assume_single_effect) ~= 0 then


        info.expected = info.expected_st;
        info.expected_ot = info.expected_ot_st;
        info.expected_direct = info.expected_direct_st
    end

    if info.threat < info.threat_st or
        bit_band(eval_flags, evaluation_flags.assume_single_effect) ~= 0 then

        info.threat = info.threat_st;
        info.threat_ot = info.threat_ot_st;
        info.threat_direct = info.threat_direct_st
    end

    if bit_band(spell.flags, spell_flags.on_next_attack) ~= 0 and
        bit_band(eval_flags, evaluation_flags.expectation_of_self) == 0 then

        spell_stats_info(secondary_info,
                         secondary_stats,
                         spells[auto_attack_spell_id],
                         loadout,
                         effects,
                         bit_bor(eval_flags, evaluation_flags.isolate_mh),
                         spell_id);

        local atk = secondary_info;
        for _, v in pairs(expectation_variations) do
            info[v] = info[v] - atk[v];
        end
        -- the replaced swing makes no rage
        if spell.power_type == powers.rage and atk.power_per_swing then
            stats.cost_lost_swing = atk.power_per_swing;
            stats.cost = stats.cost + stats.cost_lost_swing;
            if stats.cast_time ~= 0 then
                stats.cost_per_sec = stats.cost / stats.cast_time;
            end
        end
    end
    if bit_band(spell.flags, spell_flags.no_threat) ~= 0 then
        info.threat = 0;
    end

    if stats.cast_time == 0 then
        info.effect_per_sec = math.huge;
        info.threat_per_sec = math.huge
        info.cost_per_sec = math.huge;
    else
        info.effect_per_sec = info.expected / stats.cast_time;
        info.threat_per_sec = info.threat / stats.cast_time;
        info.cost_per_sec = stats.cost / stats.cast_time;
    end



    if spell.base_id == auto_attack_spell_id and (class == classes.warrior or class == classes.druid) then
        -- the white swing's own damage, without its on hit procs
        local dmg = 0;
        for i = 1, info.num_direct_effects do
            if bit_band(info[indexed_keys.direct_flags[i]], effect_flags.own_stats) == 0 then
                dmg = dmg + direct_effect_expected(info, stats, i);
            end
        end
        dmg = dmg * (1 - stats.target_avg_resi);
        local oh = bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0;
        local wpn_speed = effects.raw.wpn_delay_oh;
        if not oh then
            wpn_speed = select(3, mh_weapon(loadout, effects));
        end
        info.power_per_swing = sc.mechanics.client_white_swing_rage(stats, dmg, wpn_speed, oh, loadout, effects) +
            stats.crit * bear_crit_rage(loadout, effects);
        info.power_per_sec = 0;
        if stats.cast_time ~= 0 then
            info.power_per_sec = info.power_per_swing / stats.cast_time;
        end
    elseif spell.base_id == auto_attack_spell_id and effects.raw.wpn_delay_oh > 0 and
        talent_pts(effects, talent_idx.combat_potency) ~= 0 then
        info.power_per_swing = 0;
        if bit_band(eval_flags, evaluation_flags.isolate_oh) ~= 0 then
            info.power_per_swing = stats.hit * 0.2 * talent_pts(effects, talent_idx.combat_potency) * dummy("combat_potency_energy");
        end
        info.power_per_sec = (stats.cast_time ~= 0 and info.power_per_swing / stats.cast_time) or 0;
    else
        info.power_per_swing, info.power_per_sec = nil, nil;
    end

    if effects.raw.wpn_delay_oh > 0 and
        bit_band(anycomp.flags, dual_wield_flags) == dual_wield_flags and
        bit_band(eval_flags, isolate_hand_flags) == 0 then
        -- evaluate dual wield combined weapons

        spell_stats_info(secondary_info,
                         secondary_stats,
                         spell,
                         loadout,
                         effects,
                         bit_bor(eval_flags, evaluation_flags.isolate_oh),
                         spell_id);

        info.oh_info = secondary_info;
        info.oh_stats = secondary_stats;

        for _, v in pairs(expectation_variations) do
            info[v] = info[v] + info.oh_info[v];
        end

        info.effect_per_sec = info.effect_per_sec + info.oh_info.effect_per_sec;
        info.threat_per_sec = info.threat_per_sec + info.oh_info.threat_per_sec;
        if info.power_per_sec then
            info.power_per_sec = info.power_per_sec + info.oh_info.power_per_sec;
        end
    else
        info.oh_info, info.oh_stats = nil, nil;
    end

    if info.expected_st == 0 then
        info.aoe_to_single_ratio = math.huge;
    else
        info.aoe_to_single_ratio = info.expected_optimistic/info.expected_st;
    end

    if stats.cost == 0 then
        info.effect_per_cost = math.huge;
        info.threat_per_cost = math.huge;
    else
        info.effect_per_cost = info.expected / stats.cost;
        info.threat_per_cost = info.threat / stats.cost;
    end

    if info.num_direct_effects > 0 then

        info.min_noncrit_if_hit1 = info.min_noncrit_if_hit1 * stats.hit_inflation;
        info.max_noncrit_if_hit1 = info.max_noncrit_if_hit1 * stats.hit_inflation;
        info.min_crit_if_hit1 = info.min_crit_if_hit1 * stats.hit_inflation;
        info.max_crit_if_hit1 = info.max_crit_if_hit1 * stats.hit_inflation;
    end

    if info.num_periodic_effects > 0 then
        info.longest_ot_duration = info.longest_ot_duration or 0;
        for i = 2, info.num_periodic_effects do
            info.longest_ot_duration = math_max(info.longest_ot_duration, info[indexed_keys.ot_dur[i]]);
        end
        info.effect_per_dur = 0;
        if info.longest_ot_duration ~= 0 then
            info.effect_per_dur = info.expected_ot / info.longest_ot_duration;
        end

        info.ot_min_noncrit_if_hit1 = info.ot_min_noncrit_if_hit1 * stats.hit_inflation;
        info.ot_max_noncrit_if_hit1 = info.ot_max_noncrit_if_hit1 * stats.hit_inflation;
        info.ot_min_crit_if_hit1 = info.ot_min_crit_if_hit1 * stats.hit_inflation;
        info.ot_max_crit_if_hit1 = info.ot_max_crit_if_hit1 * stats.hit_inflation;
    end

end

local function cast_until_oom(spell_effect, spell, stats, loadout, effects, calculating_weights, eval_flags)

    if spell.power_type ~= powers.mana then
        spell_effect.num_casts_until_oom = nil;
        spell_effect.effect_until_oom = nil;
        spell_effect.time_until_oom = nil;
        spell_effect.mp1 = nil;
        return;
    end

    local mana = effects.raw.mana;
    if bit_band(eval_flags, evaluation_flags.at_max_mana) ~= 0 then
        mana = mana + loadout.resources_max[powers.mana];
    else
        mana = mana + loadout.resources[powers.mana];
    end

    local spirit = loadout.stats[attr.spirit] + effects.by_attr.stat_flat[attr.spirit];
    local intellect = loadout.stats[attr.intellect] + effects.by_attr.stat_flat[attr.intellect];

    local spirit_regen = spirit_mana_regen(loadout.lvl, spirit, intellect);

    if not calculating_weights then
        -- whole mana per 2 s tick
        spirit_regen = 0.5 * math_ceil(2 * spirit_regen);
    end
    local mp5 = effects.raw.mp5_flat
        +
        (effects.raw.mana + loadout.resources_max[powers.mana]) * effects.raw.perc_max_mana_as_mp5
        +
        effects.raw.mp5_from_int_mod * (loadout.stats[attr.intellect] +
            effects.by_attr.stat_flat[attr.intellect]);

    local mp1_casting =
        0.2 * mp5 +
        spirit_regen * math_max(0, math_min(1.0, effects.raw.regen_while_casting));

    --  don't use dynamic mana regen lua api for now
    --calculating_weights = true;
    --if not calculating_weights then
    --    local _, x = GetManaRegen()
    --    mp1_casting = x;
    --end

    local resource_loss_per_sec = spell_effect.cost_per_sec - mp1_casting;
    spell_effect.mana = mana;

    if resource_loss_per_sec <= 0 or spell_effect.cost_per_sec == math.huge then
        spell_effect.num_casts_until_oom = math.huge;
        spell_effect.effect_until_oom = math.huge;
        spell_effect.time_until_oom = math.huge;
        spell_effect.mp1 = mp1_casting;
    else
        spell_effect.time_until_oom = mana / resource_loss_per_sec;
        spell_effect.num_casts_until_oom = spell_effect.time_until_oom / stats.cast_time;
        spell_effect.effect_until_oom = spell_effect.num_casts_until_oom * spell_effect.expected;
        spell_effect.mp1 = mp1_casting;
    end
end

if class == classes.shaman then
    special_abilities = {
    };
elseif class == classes.priest then
    special_abilities = {
    };
elseif class == classes.druid then
    special_abilities = {
    };
elseif class == classes.warlock then
    special_abilities = {
    };
elseif class == classes.paladin then
    special_abilities = {
    };
elseif class == classes.mage then
    special_abilities = {
    };
else
    special_abilities = {};
end

local function resource_regen_info(info, spell, spell_id, loadout, effects, eval_flags)

    if not effects.finalized and __spellcoda_debug__ then
        print("CALLING SPELL INFO FOR SPELL WITHOUT FINALIZED EFFECTS");
    end

    local min;
    local bid = spell.base_id;
    local direct = spell.direct;
    local periodic = spell.periodic;
    local clvl = loadout.lvl;

    info.tick_restored = 0;
    info.tick_chance = 1.0;
    info.restored = 0;
    info.ticks = 0;

    if direct then

        if direct.per_lvl_sq == 0 then
            local lvl_diff_applicable = math_max(0,
                math_min(clvl - spell.lvl_req, spell.lvl_max - spell.lvl_req));
            min = direct.min + direct.per_lvl * lvl_diff_applicable;
        else
            local added_effect = direct.per_lvl * clvl + direct.per_lvl_sq * clvl * clvl;
            min = direct.min * (direct.base_min + added_effect);
        end
        local added = 0;
        if direct.coef_attr or direct.coef_block_value then
            min = min + direct.coef * stats_scaling_value(direct, loadout, effects);
        elseif direct.coef ~= 0 then
            added = stats_sp(0, bid, direct, spell, loadout, effects);
        end

        min =
            (
                (
                    (min + (effects.ability.base_mod_flat[bid] or 0.0))
                    *
                    (1.0 + (effects.ability.base_mod[bid] or 0.0))
                )
                +
                (effects.ability.effect_mod_flat[bid] or 0.0)
                +
                added
            )
            *
            (1.0 + (effects.ability.effect_mod[bid] or 0.0));

        info.restored = min;
    end
    if periodic then

        if periodic.per_lvl_sq == 0 then
            local lvl_diff_applicable = math_max(0,
                math_min(clvl - spell.lvl_req, spell.lvl_max - spell.lvl_req));
            min = periodic.min + periodic.per_lvl * lvl_diff_applicable;
        else
            local added_effect = periodic.per_lvl * clvl + periodic.per_lvl_sq * clvl * clvl;
            min = periodic.min * (periodic.base_min + added_effect);
        end
        local added = 0;
        if periodic.coef_attr or periodic.coef_block_value then
            min = min + periodic.coef * stats_scaling_value(periodic, loadout, effects);
        elseif periodic.coef ~= 0 then
            added = stats_sp(0, bid, periodic, spell, loadout, effects);
        end

        min =
            (
                (
                    (min + (effects.ability.base_mod_ot_flat[bid] or 0.0))
                    *
                    (1.0 + (effects.ability.base_mod_ot[bid] or 0.0))
                )
                +
                (effects.ability.effect_mod_ot_flat[bid] or 0.0)
                +
                added
            )
            *
            (1.0 + (effects.ability.effect_mod_ot[bid] or 0.0));

        info.dur =
            (periodic.dur + (effects.ability.extra_dur_flat[bid] or 0.0))
            *
            (1.0 + (effects.ability.extra_dur[bid] or 0.0));
        info.tick_time =
            periodic.tick_time + (effects.ability.extra_tick_time_flat[bid] or 0.0);

        if bit_band(spell.flags, spell_flags.ot_haste_improved) ~= 0 then
            local haste_mul = 1.0 +
                0.01*(loadout.spell_haste_rating+effects.raw.spell_haste_rating_flat)/
                    (loadout.cr_scaling * cr_weights[CR_HASTE_SPELL]);
            haste_mul = haste_mul * effects.mul.raw.cast_haste * (effects.mul.ability.cast_haste[bid] or 1);
            info.dur = info.dur/haste_mul;
            info.tick_time = info.tick_time/haste_mul;
        end

        if bit_band(periodic.flags, comp_flags.per_swing) ~= 0 then
            info.tick_time = mh_swing_time(loadout, effects);
            info.tick_chance = per_swing_chance(periodic, loadout, effects, eval_flags or 0);
        end

        info.ticks = info.dur / info.tick_time;

        info.tick_restored = min;
    end

    if bit_band(spell.flags, spell_flags.regen_pct) ~= 0 then
        -- percentage off mana regen

        local casting_regen = effects.raw.regen_while_casting;
        if get_buff(loadout, "player", spell_id, true) then
            casting_regen = casting_regen - 1.0;
        end
        casting_regen = math_max(0, math_min(1.0, casting_regen));

        -- evocate, innervate etc
        local spirit = loadout.stats[attr.spirit] + effects.by_attr.stat_flat[attr.spirit];
        local intellect = loadout.stats[attr.intellect] + effects.by_attr.stat_flat[attr.intellect];
        -- Prevents combat casting regen % gained from this ability affecting this evaluation
        -- This becomes mana restored otherwise not gained from normal % regen while casting
        -- spirit regen is per 1 s and mp5 per 5 s, scaled to the tick (1 s on forever, 2 s elsewhere)
        -- without a periodic component info.tick_time is not set by this spell, nothing restored over time
        local tick_time = periodic and info.tick_time or 0;
        info.tick_restored =
            (1.0 - casting_regen + info.tick_restored) * spirit_mana_regen(loadout.lvl, spirit, intellect) * tick_time
            +
            info.tick_restored * 0.2 * tick_time * effects.raw.mp5_flat; -- NOTE: mp5 does benefit from the modifier too

    elseif bit_band(spell.flags, spell_flags.regen_max_pct) ~= 0 then
        info.tick_restored = info.tick_restored * loadout.resources_max[powers.mana];
        info.restored = info.restored * loadout.resources_max[powers.mana];
    end

    info.cost = spell.power_type == powers.mana and stats_cost(bid, spell, loadout, effects) or 0;
    info.total_restored = info.restored + info.tick_restored * info.tick_chance * info.ticks - info.cost;
end

local function only_threat_info(info, stats, spell, loadout, effects, eval_flags)

    if not effects.finalized and __spellcoda_debug__ then
        print("CALLING SPELL INFO FOR SPELL WITHOUT FINALIZED EFFECTS");
    end
    local bid = spell.base_id;
    local anycomp = spell.direct or spell.periodic;

    eval_flags = eval_flags or 0;
    eval_flags = bit_bor(eval_flags, mandatory_flags_by_spell(anycomp));

    local num_unbounded_targets = config.settings.loadout_unbounded_aoe_targets;
    local direct = spell.direct;
    if direct then

        stats.attack_skill, stats.attack_skill_sheet, stats.attack_subclass =
            stats_attack_skill(direct, spell, loadout, effects, eval_flags);
        stats.miss, stats.extra_hit, stats.target_avg_resi =
            stats_hit(0, stats.attack_skill, stats.attack_subclass, bid, direct, spell, loadout, effects, eval_flags);
        stats.threat_mod_flat, stats.threat_mod = stats_threat_mod(bid, direct, spell, effects);
        stats.block = 0;
        stats.crit = 0;
        stats.block_amount = 0;
        stats.target_dr = 0;
        stats.dodge, stats.parry = stats_avoidances(stats.attack_skill, direct, spell, loadout, effects);
        stats.hit = 1.0 - stats.miss - stats.dodge - stats.parry;
        -- TODO: avoidances

        local extra_jumps;
        if effects.ability.jumps_flat[bid] then
            extra_jumps = effects.ability.jumps_flat[bid];
            if bit_band(direct.flags, comp_flags.native_jumps) == 0 and
                extra_jumps ~= 0 then 

                extra_jumps = extra_jumps - 1;
            end
        else 
            extra_jumps = 0;
        end
        stats.direct_jumps = (direct.jumps or 0) + extra_jumps;

        local flat_threat = stats.threat_mod_flat;
        if spell.direct then
            flat_threat = flat_threat + (spell.direct.threat_mod_flat or 0.0);
        end
        info.threat_direct_st = (1.0 + stats.threat_mod) *
             (stats.hit * (flat_threat));
        info.threat_direct = info.threat_direct_st;

        if bit_band(spell.direct.flags, comp_flags.unbounded_aoe) ~= 0 then
            info.threat_direct = info.threat_direct_st * num_unbounded_targets;
        end
    else
        info.threat_direct_st = 0;
        info.threat_direct = 0;
    end

    -- Assume there are no periodic such spells
    info.threat_ot_st = 0;
    info.threat_ot = 0;

    info.threat_st = info.threat_direct_st + info.threat_ot_st
    info.threat = info.threat_direct + info.threat_ot

    if stats.direct_jumps then
        local threat_added = info.threat_direct_st * stats.direct_jumps;
        info.threat_direct = info.threat_direct + threat_added;
        info.threat = info.threat + threat_added;
    end

    if info.threat < info.threat_st or
        bit_band(eval_flags, evaluation_flags.assume_single_effect) ~= 0 then

        info.threat = info.threat_st;
        info.threat_ot = info.threat_ot_st;
        info.threat_direct = info.threat_direct_st
    end

    stats.cost_actual, stats.original_base_cost = stats_cost(bid, spell, loadout, effects);
    stats.cost = stats_avg_cost(stats.cost_actual, stats, bid, spell, loadout, effects);
    stats.cast_time, stats.cast_time_nogcd, stats.gcd =
        stats_cast_time(stats, bid, anycomp, spell, loadout, effects, eval_flags);

    if stats.cost == 0 then
        info.threat_per_cost = math.huge;
    else
        info.threat_per_cost = info.threat/stats.cost;
    end
    if stats.cast_time == 0 then
        info.threat_per_sec = math.huge;
    else
        info.threat_per_sec = info.threat/stats.cast_time;
    end
end

-- PvE target attacking player
local pve_attack_table_player_hit = {
    "player_miss",
    "player_dodge",
    "player_parry",
    "player_block",
    "player_crush",
    "player_crit",
};

local function effective_hp_info(info, loadout, effects, eval_flags)

    if not effects.finalized and __spellcoda_debug__ then
        print("CALLING SPELL INFO FOR SPELL WITHOUT FINALIZED EFFECTS");
    end

    eval_flags = eval_flags or 0;

    local clvl = loadout.lvl;
    local tlvl = loadout.target_lvl;

     -- attack skill of target
    local attack_skill = 5*tlvl;
    -- defense skill of player
    info.player_defense = loadout.defense +
        effects.raw.defense_skill_rating_flat/(loadout.cr_scaling * cr_weights[combat_ratings.CR_DEFENSE_SKILL]);

    local skill_diff = info.player_defense - attack_skill;

    info.player_miss = math_min(1, math_max(0,
        0.05
        -
        effects.raw.attacker_melee_hit
        +
        0.0004*skill_diff
    ));

    local per_def = 0.0004;

    -- sheet uses active defense skill and attacker skill as clvl*5
    local sheet_skill_diff = loadout.defense - clvl*5;

    info.player_dodge = math_min(1, math_max(0,
        loadout.dodge - per_def * (loadout.defense - clvl*5) -- use sheet dodge as base but remove defense factor
        +
        effects.raw.dodge
        +
        0.01*effects.raw.dodge_rating_flat/(loadout.cr_scaling * cr_weights[combat_ratings.CR_DODGE])
        +
        per_def*skill_diff
    ));

    -- if parry is not learned, sheet parry seem to consistently 0
    if loadout.parry ~= 0 then
        info.player_parry = math_min(1, math_max(0,
            loadout.parry - per_def * (loadout.defense - clvl*5)
            +
            effects.raw.parry
            +
            0.01*effects.raw.parry_rating_flat/(loadout.cr_scaling * cr_weights[combat_ratings.CR_PARRY])
            +
            per_def*skill_diff
        ));
    else
        info.player_parry = 0;
    end

    if effects.raw.can_block > 0 then
        info.player_block = math_min(1, math_max(0,
            loadout.block - per_def * (loadout.defense - clvl*5)
            +
            effects.raw.block
            +
            0.01*effects.raw.block_rating_flat/(loadout.cr_scaling * cr_weights[combat_ratings.CR_BLOCK])
            +
            per_def*skill_diff
        ));
    else
        info.player_block = 0;
    end

    -- defense above the level's maximum (gear, talents) does not lower crushing blows
    local crush_skill_diff = math_min(info.player_defense, clvl*5) - attack_skill;
    if crush_skill_diff <= -15 then
        info.player_crush = math_min(1, math_max(0,
            -crush_skill_diff*0.02 - 0.15
        ));
    else
        info.player_crush = 0;
    end

    info.player_crit = math_min(1, math_max(0,
        0.05
        +
        effects.raw.attacker_melee_crit
        -
        per_def*skill_diff
        -
        0.01*(loadout.resilience_crit_taken_rating + effects.raw.resilience_crit_taken_rating_flat)/
            (loadout.cr_scaling * cr_weights[combat_ratings.CR_RESILIENCE_CRIT_TAKEN])
    ));

    local crit = info.player_crit;
    local crush = info.player_crush;
    local p_sum = 0.0;

    for _, v in ipairs(pve_attack_table_player_hit) do
        info[v] = math_min(info[v], 1.0 - p_sum);
        p_sum = p_sum + info[v];
    end
    -- normal hit becomes remainder
    info.player_hit = 1.0 - p_sum;
    info.player_crit_excess = crit - info.player_crit; -- crit pushed off attack table
    info.player_crush_excess = crush - info.player_crush; -- crush pushed off attack table

    info.player_resil = loadout.resilience_crit_taken_rating + effects.raw.resilience_crit_taken_rating_flat;

    info.player_crit_mod = 2.0 *
        (1.0 - 0.01*(loadout.resilience_dmg_taken_rating + effects.raw.resilience_dmg_taken_rating_flat)/
            (loadout.cr_scaling * cr_weights[combat_ratings.CR_RESILIENCE_PLAYER_DAMAGE_TAKEN]));

    -- the sum of the attack table probabilities is now 1.0 and we do weighted multipliers
    local avg_multiplier =
        info.player_miss    * 0.0 +
        info.player_dodge   * 0.0 +
        info.player_parry   * 0.0 +
        info.player_block   * 1.0 + -- block value ignored, we generalize for any incoming damage number
        info.player_crush   * 1.5 +
        info.player_crit    * info.player_crit_mod +
        info.player_hit     * 1.0;

    info.player_armor = loadout.armor + effects.by_school.res_flat[schools.physical];
    info.player_armor_dr = armor_dr_calc(info.player_armor, tlvl);

    info.player_vuln_phys = effects.mul.raw.player_vuln_phys;

    local avg_dmg_taken_multiplier = avg_multiplier * (1.0 - info.player_armor_dr) * info.player_vuln_phys;
    info.player_dr_total = 1.0 - avg_dmg_taken_multiplier;

    if bit_band(eval_flags, evaluation_flags.at_max_hp) ~= 0 then
        info.player_hp = loadout.player_hp_max;
    else
        info.player_hp = loadout.player_hp;
    end
    info.player_hp = info.player_hp + effects.raw.hp_flat;

    if avg_dmg_taken_multiplier == 0 then
        info.ehp = math.huge;
    else
        info.ehp = info.player_hp/avg_dmg_taken_multiplier;
    end
end

local function dummy_cast_until_oom_info(info, stats, spell_id, loadout, effects)
    -- spells we don't extensively compute but should show ingame available cost or cast time
    local cost, resource_name = spell_cost(spell_id);
    cost = cost or 0.0;
    local cast_time = spell_cast_time(spell_id);
    cast_time = cast_time or 0.0;
    stats.cast_time = cast_time;

    -- filling with dummies to fit cast until oom signature
    stats.cost = cost;
    stats.cast_time = cast_time;
    stats.regen_while_casting = effects.raw.regen_while_casting;
    if cast_time == 0 then
        info.cost_per_sec = math.huge;
    else
        info.cost_per_sec = cost/cast_time;
    end
    info.expected = 0
    if not spells[spell_id] or resource_name ~= "MANA" then
        stats.cast_time = 0.0;
        info.time_until_oom = nil;
        info.num_casts_until_oom = nil;
    else
        cast_until_oom(info, spells[spell_id], stats, loadout, effects, false, 0);
    end
end

-- vanilla baseline
local dmg_magic_stat_weights = {
    { display = "SP", key = "sp", normalize_to = true},
    { display = "Int", key = "int"},
    { display = "Spirit", key = "spirit"},
    { display = "Crit", key = "crit_rating"},
    { display = "Hit", key = "hit_rating"},
    { display = client_matches(client_flags.forever) and "Pierce" or "Pen", key = "spell_pen"},
    { display = "MP5", key = "mp5"},
};

local heal_stat_weights = {
    { display = "HP", key = "sp", normalize_to = true},
    { display = "Int", key = "int"},
    { display = "Spirit", key = "spirit"},
    { display = "MP5", key = "mp5"},
    { display = "Crit", key = "crit_rating"},
};

local melee_stat_weights = {
    { display = "AP", key = "ap", normalize_to = true},
    { display = "Str", key = "str"},
    { display = "Agi", key= "agi"},
    { display = "Crit", key = "crit_rating"},
    { display = "Hit", key = "hit_rating"},
};
local ranged_stat_weights = {
    { display = "RAP", key = "rap", normalize_to = true},
    { display = "Agi", key= "agi"},
    { display = "Crit", key = "crit_rating"},
    { display = "Hit", key = "hit_rating"},
};

-- vanilla only
if client_matches(client_flags.vanilla) then
    for _, v in ipairs({melee_stat_weights, ranged_stat_weights}) do
        v[#v+1] = {display = "Skill", key = "weapon_skill"};
    end
end

-- tbc and beyond
if client_matches(bit_bnot(bit_bor(client_flags.vanilla, client_flags.forever))) then
    for _, v in ipairs({dmg_magic_stat_weights, heal_stat_weights, melee_stat_weights, ranged_stat_weights}) do
        v[#v+1] = {display = "Haste", key = "haste_rating"};
    end
    for _, v in ipairs({melee_stat_weights, ranged_stat_weights}) do
        if not client_matches(client_flags.forever) then
            v[#v+1] = {display = "Expr", key = "expertise_rating"};
        end
        v[#v+1] = {display = "Pen", key = "armor_pen"};
    end
end

local info_diff = {};
local spell_stats_diffed = {};
local diff = manual_effects_zero_diff();
local effects_diffed = {};
empty_effects(effects_diffed);
local effects_diffed_saved = {};

-- what a weighing evaluates and which info fields its deltas read; huge_zero: a huge result counts as no gain,
-- optional: no delta while the field is missing or huge without the change
local weighing = {
    spell = {
        metrics = {
            { field = "expected", delta = "effect_delta", weight = "effect_weight" },
            { field = "effect_per_sec", delta = "effect_per_sec_delta", weight = "effect_per_sec_weight", huge_zero = true },
            { field = "effect_until_oom", delta = "effect_until_oom_delta", weight = "effect_until_oom_weight", optional = true },
        },
        normalize_by = { "effect_per_sec_delta", "effect_delta" },
        evaluate = function(info, loadout, effects, spell, eval_flags, spell_id)
            spell_stats_info(info, spell_stats_diffed, spell, loadout, effects, eval_flags, spell_id);
            cast_until_oom(info, spell, spell_stats_diffed, loadout, effects, true, 0);
        end,
        last = {},
    },
    ehp = {
        list = {
            { display = "Stam", key = "stam", normalize_to = true },
            { display = "Armor", key = "armor" },
            { display = "Agi", key = "agi" },
            { display = "Def", key = "defense_skill_rating" },
            { display = "Dodge", key = "dodge_rating" },
            { display = "Parry", key = "parry_rating",
              available = function(loadout) return loadout.parry ~= 0; end },
            { display = "Block", key = "block_rating",
              available = function(_, effects) return effects.raw.can_block > 0; end },
        },
        metrics = {
            { field = "ehp", delta = "ehp_delta", weight = "ehp_weight", huge_zero = true },
        },
        normalize_by = { "ehp_delta" },
        evaluate = function(info, loadout, effects)
            effective_hp_info(info, loadout, effects, 0);
        end,
        last = {},
    },
};
if client_matches(bit_bnot(bit_bor(client_flags.vanilla, client_flags.forever))) then
    local list = weighing.ehp.list;
    list[#list + 1] = { display = "Resil", key = "resilience_rating" };
end

-- each weight's gain from one more of its stat, normalized to the list's normalize_to entry or, without a gain
-- there, to the smallest gain in the first of normalize_by that has one; entries not available get skip
local function weigh_stats(how, weights, normal_info, loadout, effects, spell, eval_flags, spell_id)

    local metrics = how.metrics;
    local normalize_table;

    cpy_effects(effects_diffed, effects);
    effects_save_diff_written(effects_diffed, effects_diffed_saved);

    for _, v in ipairs(weights) do
        if v.normalize_to then
            normalize_table = v;
        end
        v.skip = v.available and not v.available(loadout, effects) or nil;
        if v.skip then
            for _, m in ipairs(metrics) do
                v[m.delta] = 0;
            end
        else
            diff[v.key] = 1;

            effects_add_manual_diff(loadout, effects_diffed, diff);
            effects_finalize_forced(loadout, effects_diffed)

            how.evaluate(info_diff, loadout, effects_diffed, spell, eval_flags, spell_id);

            diff[v.key] = 0;
            effects_restore_diff_written(effects_diffed, effects_diffed_saved);

            for _, m in ipairs(metrics) do
                local before = normal_info[m.field];
                local after = info_diff[m.field];
                if m.optional and (not before or before == math.huge) then
                    v[m.delta] = nil;
                elseif m.huge_zero and after == math.huge then
                    -- because (math.huge - math.huge) != 0
                    v[m.delta] = 0;
                else
                    v[m.delta] = after - before;
                end
            end
        end
    end

    local eps = 0.000000001;
    local first = how.normalize_by[1];
    if normalize_table[first] < eps then
        local lowest = math.huge;
        for _, key in ipairs(how.normalize_by) do
            if lowest == math.huge and (key == first or normalize_table[key] < eps) then
                for _, v in ipairs(weights) do
                    if not v.skip and v[key] > eps and v[key] < lowest then
                        lowest = v[key];
                        normalize_table = v;
                    end
                end
            end
        end
        if lowest == math.huge or normalize_table[first] == 0 then
            normalize_table = nil;
        end
    end

    for _, m in ipairs(metrics) do
        local by = normalize_table and normalize_table[m.delta];
        for _, v in ipairs(weights) do
            if by and by ~= 0 and v[m.delta] then
                v[m.weight] = v[m.delta]/by;
            else
                v[m.weight] = 0;
            end
        end
    end

    return normalize_table;
end

-- action button tooltips are set again on every cooldown update, the calculator plan can change without a loadout read
local function stat_weights(normal_info, spell, loadout, effects, eval_flags, spell_id)

    local last = weighing.spell.last;
    local settings = config.settings;
    local read_id = loadout_read_id();
    if last.weights and
        last.read_id == read_id and
        last.spell == spell and
        last.spell_id == spell_id and
        last.loadout == loadout and
        last.effects == effects and
        last.eval_flags == eval_flags and
        last.calculator_mode == loadout.calculator_mode and
        last.average_proc_effects == settings.general_average_proc_effects and
        last.on_hit_procs == settings.general_on_hit_procs and
        last.behind_target == settings.loadout_behind_target and
        last.unbounded_aoe_targets == settings.loadout_unbounded_aoe_targets and
        not __sc_frame:IsShown() then

        return last.weights, last.normalize_table;
    end
    last.weights = nil;

    local weights;
    -- a source alias as the view it is evaluated through, a buff alias as the attack it changes, a damage share as
    -- its damage spell
    local weighed = source_alias_view(spell, loadout);
    if bit_band(weighed.flags, spell_flags.alias) ~= 0 and spells[weighed.alias] then
        weighed = spells[weighed.alias];
    elseif weighed.damage_share_of then
        weighed = spells[weighed.damage_share_of];
    end
    local anycomp = weighed.direct or weighed.periodic;
    if bit_band(weighed.flags, heal_or_absorb_flags) ~= 0 then
        weights = heal_stat_weights;
    elseif bit_band(weighed.flags, spell_flags.requires_ranged_slot) ~= 0 then
    --elseif bit_band(anycomp.flags, comp_flags.applies_ranged) ~= 0 then
        weights = ranged_stat_weights;
    elseif anycomp.school1 ~= schools.physical then
        weights = dmg_magic_stat_weights;
    else
        weights = melee_stat_weights;
    end

    local normalize_table = weigh_stats(weighing.spell, weights, normal_info, loadout, effects, spell, eval_flags, spell_id);

    last.read_id = read_id;
    last.spell = spell;
    last.spell_id = spell_id;
    last.loadout = loadout;
    last.effects = effects;
    last.eval_flags = eval_flags;
    last.calculator_mode = loadout.calculator_mode;
    last.average_proc_effects = settings.general_average_proc_effects;
    last.on_hit_procs = settings.general_on_hit_procs;
    last.behind_target = settings.loadout_behind_target;
    last.unbounded_aoe_targets = settings.loadout_unbounded_aoe_targets;
    last.weights = weights;
    last.normalize_table = normalize_table;

    return weights, normalize_table;
end

-- effective health gained per stat, normal_info from calc_effective_hp with the finalized effects
local function ehp_stat_weights(normal_info, loadout, effects)

    local how = weighing.ehp;
    local last = how.last;
    local read_id = loadout_read_id();
    if last.weights and
        last.read_id == read_id and
        last.loadout == loadout and
        last.effects == effects and
        last.calculator_mode == loadout.calculator_mode and
        not __sc_frame:IsShown() then

        return last.weights, last.normalize_table;
    end
    last.weights = nil;

    local normalize_table = weigh_stats(how, how.list, normal_info, loadout, effects);

    last.read_id = read_id;
    last.loadout = loadout;
    last.effects = effects;
    last.calculator_mode = loadout.calculator_mode;
    last.weights = how.list;
    last.normalize_table = normalize_table;

    return how.list, normalize_table;
end

-- gain of a buff spell such as Slice and Dice, evaluated as the difference it makes to the aliased spell
local function eval_buff_alias(alias_info, info, stats, spell, loadout, effects, eval_flags, spell_id)
    for _, v in pairs(expectation_variations) do
        info[v] = 0;
    end
    info.num_periodic_effects = 0;
    info.num_direct_effects = 0;

    local auras = class_buffs[spell_id];
    local alias_id = spell.alias;
    local active = get_buff(loadout, "player", spell_id, true) ~= nil;

    spell_stats_info(alias_info, stats, spells[alias_id], loadout, effects, eval_flags, alias_id);
    local effect_per_sec = alias_info.effect_per_sec;
    local threat_per_sec = alias_info.threat_per_sec;

    -- forced so that buffs already reflected in client queries, like attack speed, are toggled on top
    apply_effect(effects, spell_id, auras, true, 1, active, true);
    spell_stats_info(alias_info, stats, spells[alias_id], loadout, effects, eval_flags, alias_id);
    apply_effect(effects, spell_id, auras, true, 1, not active, true);

    if active then
        info.effect_per_sec = effect_per_sec - alias_info.effect_per_sec;
        info.threat_per_sec = threat_per_sec - alias_info.threat_per_sec;
    else
        info.effect_per_sec = alias_info.effect_per_sec - effect_per_sec;
        info.threat_per_sec = alias_info.threat_per_sec - threat_per_sec;
    end
    info.effect_per_dur = info.effect_per_sec;
    stats_for_spell(stats, spell, loadout, effects, eval_flags);
    info.longest_ot_duration = stats.dur_ot;

    info.expected_ot_st = info.effect_per_sec*stats.dur_ot;
    info.expected_ot = info.expected_ot_st;
    info.expected_st = info.expected_ot;
    info.expected = info.expected_st;

    info.threat_ot_st = info.threat_per_sec*stats.dur_ot;
    info.threat_ot = info.threat_ot_st;
    info.threat_st = info.threat_ot;
    info.threat = info.threat_st;

    if stats.cast_time == 0 then
        info.effect_per_sec = math.huge;
        info.threat_per_sec = math.huge
        info.cost_per_sec = math.huge
    else
        info.effect_per_sec = info.expected / stats.cast_time;
        info.threat_per_sec = info.threat / stats.cast_time;
        info.cost_per_sec = stats.cost / stats.cast_time;
    end

    if stats.cost == 0 then
        info.effect_per_cost = math.huge;
        info.threat_per_cost = math.huge;
    else
        info.effect_per_cost = info.expected / stats.cost;
        info.threat_per_cost = info.threat / stats.cost;
    end

end

local alias_info = {};

-- alias spells are evaluated through their buff or through the alias component of a source
for spell_id, spell in pairs(spells) do
    if bit_band(spell.flags, spell_flags.alias) ~= 0 and not class_buffs[spell_id] and not spell.alias_comps then
        spell.flags = bit_band(spell.flags, bit_bnot(spell_flags.eval));
    end
end

local source_alias_views = {};
for _, spell in pairs(spells) do
    if spell.alias_comps then
        source_alias_views[spell] = {};
    end
end
-- in a function, the nested loops would take locals of the main chunk
(function()
    for source_id, source in pairs(spells) do
        if source.alias_comp then
            for spell, views in pairs(source_alias_views) do
                for _, base_id in ipairs(spell.alias_comps) do
                    if base_id == source.base_id then
                        local view = {};
                        for k, v in pairs(spell) do
                            view[k] = v;
                        end
                        view.alias_comps = nil;
                        view.flags = bit_band(spell.flags, bit_bnot(spell_flags.alias));
                        view.direct = source.alias_comp.direct;
                        view.periodic = source.alias_comp.periodic;
                        view.lvl_req = source.lvl_req;
                        view.lvl_max = source.lvl_max;
                        view.lvl_outdated = source.lvl_outdated;
                        view.beneficiary_id = source.alias_comp.beneficiary_id;
                        views[source_id] = view;
                        if not views.default or view.lvl_req < views.default.lvl_req then
                            views.default = view;
                        end
                    end
                end
            end
        end
    end
    -- zero view for a source aura without alias component, e.g. a seal without Judgement damage
    for _, views in pairs(source_alias_views) do
        if views.default then
            local none = {};
            for k, v in pairs(views.default) do
                none[k] = v;
            end
            for _, kind in ipairs({"direct", "periodic"}) do
                local comp = views.default[kind];
                if comp then
                    local zero = {};
                    for k, v in pairs(comp) do
                        zero[k] = v;
                    end
                    for _, k in ipairs({"min", "max", "base_min", "base_max", "coef", "per_lvl", "per_lvl_sq",
                                        "coef_ap_min", "coef_ap_max"}) do
                        if zero[k] then
                            zero[k] = 0;
                        end
                    end
                    zero.coef_2h = nil;
                    none[kind] = zero;
                end
            end
            views.none = none;
        end
    end
end)();

source_alias_view = function(spell, loadout)
    local views = source_alias_views[spell];
    if not views then
        return spell;
    end
    local unit = "player";
    if bit_band(spell.flags, spell_flags.heal) ~= 0 then
        unit = loadout.friendly_towards;
    end
    for _, base_id in ipairs(spell.alias_comps) do
        local aura_id = get_buff_by_lname(loadout, unit, spell_lname(base_id), unit == "player", true);
        if views[aura_id] then
            return views[aura_id];
        elseif spells[aura_id] then
            return views.none;
        end
    end
    for _, base_id in ipairs(spell.alias_comps) do
        local view = views[highest_learned_rank(base_id)];
        if view then
            return view;
        end
    end
    return views.default;
end

spell_stats_info = function(info, stats, spell, loadout, effects, eval_flags, spell_id)
    spell = source_alias_view(spell, loadout);
    if bit_band(spell.flags, spell_flags.alias) == 0 then
        stats_for_spell(stats, spell, loadout, effects, eval_flags);
        spell_info(info, spell, stats, loadout, effects, eval_flags, spell_id);
    else
        eval_buff_alias(alias_info, info, stats, spell, loadout, effects, eval_flags, spell_id);
    end
end

-- loadout_changes bits an evaluation of the spell reads, the overlay keeps its labels when none of them changed
local function comp_changing_reads(spell, comp)
    local reads = 0;
    if comp then
        if bit_band(comp.flags, comp_flags.jump_amp_as_per_extra_power) ~= 0 then
            reads = bit_bor(reads, bit_lshift(1, spell.power_type));
        end
        if bit_band(comp.flags, comp_flags.heal_to_full) ~= 0 then
            reads = bit_bor(reads, loadout_changes.friendly_hp);
        end
    end
    return reads;
end

local function spell_changing_reads(spell, effects)
    local reads = bit_bor(client_changing_reads(spell, effects),
                          comp_changing_reads(spell, spell.direct),
                          comp_changing_reads(spell, spell.periodic));
    if bit_band(spell.flags, finishing_move_flags) ~= 0 then
        reads = bit_bor(reads, bit_lshift(1, powers.combopoints));
    end
    if bit_band(spell.flags, spell_flags.uses_all_power) ~= 0 then
        reads = bit_bor(reads, bit_lshift(1, spell.power_type));
    end
    -- spells evaluated as part of this one
    if bit_band(spell.flags, spell_flags.alias) ~= 0 and spells[spell.alias] then
        reads = bit_bor(reads, spell_changing_reads(spells[spell.alias], effects));
    end
    if bit_band(spell.flags, spell_flags.on_next_attack) ~= 0 and spells[auto_attack_spell_id] then
        reads = bit_bor(reads, spell_changing_reads(spells[auto_attack_spell_id], effects));
    end
    return reads;
end

-- cost before refunds, the same at any current power
local function spell_cost_actual(spell, loadout, effects)
    return (stats_cost(spell.base_id, spell, loadout, effects));
end

local function calc_spell_eval(spell, loadout, effects, eval_flags, spell_id)
    spell_stats_info(info_buffer, stats_buffer, spell, loadout, effects, eval_flags, spell_id);
    return info_buffer, stats_buffer;
end

local function calc_spell_threat(spell, loadout, effects, eval_flags)
    only_threat_info(info_buffer, stats_buffer, spell, loadout, effects, eval_flags);
    return info_buffer, stats_buffer;
end

local function calc_spell_resource_regen(spell, spell_id, loadout, effects, eval_flags)
   resource_regen_info(info_buffer, spell, spell_id, loadout, effects, eval_flags)
   return info_buffer;
end

local function calc_effective_hp(loadout, effects, eval_flags)
   effective_hp_info(info_buffer, loadout, effects, eval_flags)
   return info_buffer;
end

local function calc_spell_dummy_cast_until_oom(spell_id, loadout, effects)
    dummy_cast_until_oom_info(info_buffer, stats_buffer, spell_id, loadout, effects);
    return info_buffer, stats_buffer;
end

local function spell_diff(out, fight_type, spell, spell_id, loadout, effects_finalized, effects_d, eval_flags)

    out.name = C_Spell.GetSpellName(spell_id);

    if bit_band(spell.flags, finishing_move_flags) ~= 0 then

        -- always use max combo pts for spell these diffs
        local combo_pts = 5;
        eval_flags = bit_bor(eval_flags, bit_lshift(combo_pts, evaluation_flags.num_combo_points_bit_start));
        if spell.rank == 0 then
            out.extra = string.format("|cFFA9A9A9 CP: %d|r", combo_pts);
        else
            out.extra = string.format("|cFFA9A9A9 R%d | CP: %d|r", spell.rank, combo_pts);
        end
    else
        if spell.rank == 0 then
            out.extra = "";
        else
            out.extra = string.format("|cFFA9A9A9 "..L["Rank"].." %d|r", spell.rank);
        end
    end

    out.disp = out.name..out.extra;
    out.id = spell_id;
    out.tex = C_Spell.GetSpellTexture(spell_id);

    out.heal_like = bit_band(spell.flags, heal_or_absorb_flags) ~= 0;
    out.tank_like = false;

    if fight_types.repeated_casts == fight_type then

        local info = calc_spell_eval(spell, loadout, effects_finalized, eval_flags, spell_id);
        local normal_exp = info.expected;
        local normal_eps = info.effect_per_sec;

        effects_finalize_forced(loadout, effects_d);
        info = calc_spell_eval(spell, loadout, effects_d, eval_flags, spell_id);

        if normal_exp == 0 then
            out.effect_changed_perc = nil;
        else
            out.effect_changed_perc = 100 * (info.expected / normal_exp - 1);
        end
        if normal_eps == 0 then
            out.effect_timed_changed_perc = nil;
        else
            out.effect_timed_changed_perc = 100 * (info.effect_per_sec / normal_eps - 1);
        end

        out.effect = info.expected - normal_exp;
        out.effect_timed = info.effect_per_sec - normal_eps;
        -- rounding from undone effects is no change, as in effects_differ
        if math.abs(out.effect) <= 0.000000001 * math.max(1, math.abs(normal_exp)) then
            out.effect = 0;
            out.effect_changed_perc = 0;
        end
        if math.abs(out.effect_timed) <= 0.000000001 * math.max(1, math.abs(normal_eps)) then
            out.effect_timed = 0;
            out.effect_timed_changed_perc = 0;
        end
    else
        eval_flags = bit_bor(eval_flags, evaluation_flags.at_max_mana);
        local info, stats = calc_spell_eval(spell, loadout, effects_finalized, eval_flags, spell_id);
        cast_until_oom(info, spell, stats, loadout, effects_finalized, true, eval_flags);

        local normal_exp_until_oom = info.effect_until_oom;
        local normal_time_until_oom = info.time_until_oom;

        effects_finalize_forced(loadout, effects_d);
        info = calc_spell_eval(spell, loadout, effects_d, eval_flags, spell_id);
        cast_until_oom(info, spell, stats, loadout, effects_d, true, eval_flags);

        -- nil: no longer runs out, -math.huge: runs out now
        if info.effect_until_oom == normal_exp_until_oom then
            out.effect = 0;
            out.effect_changed_perc = 0;
        elseif normal_exp_until_oom == math.huge then
            out.effect = -math.huge;
            out.effect_changed_perc = nil;
        elseif not info.effect_until_oom or normal_exp_until_oom == 0 or info.effect_until_oom == math.huge then
            out.effect = nil;
            out.effect_changed_perc = nil;
        else
            out.effect_changed_perc = 100 * (info.effect_until_oom / normal_exp_until_oom - 1);
            out.effect = info.effect_until_oom - normal_exp_until_oom;
        end

        if info.time_until_oom == normal_time_until_oom then
            out.effect_timed = 0;
            out.effect_timed_changed_perc = 0;
        elseif normal_time_until_oom == math.huge then
            out.effect_timed = -math.huge;
            out.effect_timed_changed_perc = nil;
        elseif not info.time_until_oom or normal_time_until_oom == 0 or info.time_until_oom == math.huge then
            out.effect_timed = nil;
            out.effect_timed_changed_perc = nil;
        else
            out.effect_timed_changed_perc = 100 * (info.time_until_oom / normal_time_until_oom - 1);
            out.effect_timed = info.time_until_oom - normal_time_until_oom;
        end
    end
end

local function ehp_diff(out, loadout, effects_finalized, effects_d, eval_flags)

    out.name = L["Effective Health"];

    out.extra = string.format(" "..L["EHP"]);

    out.disp = out.name;
    out.id = spids.dodge;
    out.tex = sc.ui.ehp_tex;

    out.heal_like = false;
    out.tank_like = true;

    eval_flags = bit_bor(eval_flags, evaluation_flags.at_max_hp);
    local info = calc_effective_hp(loadout, effects_finalized, eval_flags);

    local normal_ehp = info.ehp;

    effects_finalize_forced(loadout, effects_d);
    info = calc_effective_hp(loadout, effects_d, eval_flags);

    out.effect_timed = nil;
    out.effect_timed_changed_perc = nil;

    if normal_ehp == math.huge then
        out.effect_changed_perc = nil
        out.effect = nil;
    else
        out.effect_changed_perc = 100 * (info.ehp / normal_ehp - 1);
        out.effect = info.ehp - normal_ehp;
    end
end

--------------------------------------------------------------------------------
-- a bare spell of one magic school, for lines that act as their own spell (Demonic Brand): the player's baseline
-- hit, crit and the target's average resistance there, without the modifiers of the spell that adds the line
calc.school_stats = (function()
    local comp = { school1 = 0, flags = 0 };
    local spell = { flags = 0 };
    return function(school, loadout, effects)
        comp.school1 = school;
        local _, avg_resi = stats_res(comp, spell, loadout, effects);
        local miss, _, res = stats_hit(avg_resi, nil, nil, 0, comp, spell, loadout, effects, 0);
        local crit = stats_crit(0, nil, nil, nil, 0, comp, spell, loadout, effects);
        return 1.0 - miss, crit, res;
    end;
end)();

-- tooltip only, the table is reused
calc.avoidance_details = (function()
    local t = {};
    return function(comp, spell, loadout, effects, stats, ticks)
        local sfx = (ticks and "_ot") or "";
        t.miss = stats["miss" .. sfx];
        t.dodge = stats["dodge" .. sfx];
        t.parry = stats["parry" .. sfx];
        t.hit = stats["extra_hit" .. sfx];
        t.skill = stats["attack_skill" .. sfx];
        t.melee = comp.school1 == schools.physical and bit_band(comp.flags, comp_flags.no_attack) == 0;
        if t.melee then
            local gap = loadout.target_defense - t.skill;
            t.miss_base = avoid_parts.miss(loadout, 0);
            t.miss_skill = avoid_parts.miss(loadout, gap) - t.miss_base;
            t.miss_dual_wield = avoid_parts.dual_wield(spell.base_id, effects);
            t.miss_resisted = 0.0;
        else
            local pvp = bit_band(loadout.flags, loadout_flags.target_pvp) ~= 0;
            t.miss_base = spell_miss(loadout.lvl, loadout.target_lvl, 0.0, pvp);
            t.miss_skill = 0.0;
            t.miss_dual_wield = 0.0;
            t.miss_resisted = 0.0;
            if bit_band(spell.flags, spell_flags.binary) ~= 0 then
                local _, avg_resi = stats_res(comp, spell, loadout, effects);
                if avg_resi > 0 then
                    t.miss_resisted = (1.0 - t.miss_base) * avg_resi;
                end
            end
        end
        t.gap = loadout.target_defense - t.skill;
        t.dodge_base = avoid_parts.dodge(loadout, 0);
        t.dodge_skill = avoid_parts.dodge(loadout, t.gap) - t.dodge_base;
        t.expertise = avoid_parts.expertise(comp, loadout, effects);
        t.dodge_talents = 0.0;
        if sc.mechanics.client_dodge_reduction then
            t.dodge_talents = sc.mechanics.client_dodge_reduction(spell, effects);
        end
        t.parry_base = avoid_parts.parry(loadout);
        return t;
    end;
end)();

-- tooltip only: the parts of the resistance, its share, a binary spell's added miss and the partial resist steps;
-- nil when the share is 0, the table is reused
calc.res_details = (function()
    local terms = { chances = {}, muls = {} };
    -- @src: https://royalgiraffe.github.io/partial-resist-table, chances of 0 / 25 / 50 / 75% resisted at 0, 1/3, 2/3
    -- and all of the resistance cap
    local table_points = {
        { 1.0, 0.0, 0.0, 0.0 },
        { 0.24, 0.55, 0.18, 0.03 },
        { 0.0, 0.22, 0.56, 0.22 },
        { 0.0, 0.04, 0.16, 0.8 },
    };
    local function table_steps(c, chances, muls)
        c = math_max(0, math_min(1, c));
        local seg = math_min(2, math_floor(3 * c));
        local f = 3 * c - seg;
        local n = 0;
        for k = 2, 4 do
            local p = table_points[seg + 1][k] * (1 - f) + table_points[seg + 2][k] * f;
            if p > 0 then
                n = n + 1;
                chances[n] = p;
                muls[n] = 1.25 - 0.25 * k;
            end
        end
        return n;
    end
    local resist_steps = sc.mechanics.client_resist_steps or table_steps;

    return function(comp, spell, loadout, effects, extra_hit)
        if comp.school1 == schools.physical or bit_band(spell.flags, heal_or_absorb_flags) ~= 0 or
            bit_band(comp.flags, unmitigated_comp_flags) ~= 0 then
            return nil;
        end
        terms.no_bonus = false;
        local resi, share = stats_res(comp, spell, loadout, effects, terms);
        if share == 0 and not terms.no_bonus then
            return nil;
        end
        terms.final = resi;
        terms.share = share;
        terms.binary = bit_band(spell.flags, spell_flags.binary) ~= 0;
        terms.miss_added = 0;
        terms.num_steps = 0;
        if terms.binary and share > 0 then
            local pvp = bit_band(loadout.flags, loadout_flags.target_pvp) ~= 0;
            local base_miss = spell_miss(loadout.lvl, loadout.target_lvl, 0.0, pvp);
            terms.miss_added = math_max(min_spell_miss, base_miss + (1.0 - base_miss) * share - extra_hit)
                - spell_miss(loadout.lvl, loadout.target_lvl, extra_hit, pvp);
        else
            terms.num_steps = resist_steps(terms.roll, terms.chances, terms.muls);
        end
        return terms;
    end;
end)();

-- tooltip only: the target's armor against an attack
function calc.armor_details(attack_subclass, loadout, effects)
    return stats_target_armor(attack_subclass, loadout, effects);
end

calc.fight_types                        = fight_types;
calc.evaluation_flags                   = evaluation_flags;
calc.stats_for_spell                    = stats_for_spell;
calc.spell_info                         = spell_info;
calc.cast_until_oom                     = cast_until_oom;
calc.stat_weights                       = stat_weights;
calc.ehp_stat_weights                   = ehp_stat_weights;
calc.spell_diff                         = spell_diff;
calc.ehp_diff                           = ehp_diff;
calc.resource_regen_info                = resource_regen_info;
calc.only_threat_info                   = only_threat_info;
calc.calc_spell_eval                    = calc_spell_eval;
calc.spell_cost_actual                  = spell_cost_actual;
calc.spell_changing_reads               = spell_changing_reads;
calc.source_alias_view                  = source_alias_view;
calc.calc_spell_threat                  = calc_spell_threat;
calc.calc_spell_resource_regen          = calc_spell_resource_regen;
calc.calc_effective_hp                  = calc_effective_hp;
calc.calc_spell_dummy_cast_until_oom    = calc_spell_dummy_cast_until_oom;

sc.calc                                 = calc;

