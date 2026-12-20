local _, sc = ...;

local L                                             = sc.L;

local spells                                        = sc.spells;
local schools                                       = sc.schools;
local powers                                        = sc.powers;
local spell_flags                                   = sc.spell_flags;
local comp_flags                                    = sc.comp_flags;
local auto_attack_spell_id                          = sc.auto_attack_spell_id;
local auto_wand_spell_id                            = sc.auto_wand_spell_id;

local combat_ratings                                = sc.utils.combat_ratings;
local client_matches                                = sc.utils.client_matches;
local client_flags                                  = sc.client_flags;
local min_spell_miss                                = client_matches(client_flags.forever) and 0.0 or 0.01;

local bit_band                                      = bit.band;
local bit_bor                                       = bit.bor;
local bit_lshift                                    = bit.lshift;
local bit_rshift                                    = bit.rshift;
local math_min                                      = math.min;
local math_max                                      = math.max;
local math_floor                                    = math.floor;

local config                                        = sc.config;

local loadout_flags                                 = sc.loadouts.loadout_flags;

local feral_skill                                   = sc.equipment.feral_skill;

local dps_per_ap                                    = sc.scaling.dps_per_ap;
local cr_weights                                    = sc.scaling.cr_weights;

local effect_flags                                  = sc.calc.effect_flags;
local add_extra_effect                              = sc.calc.add_extra_effect;
local indexed_keys                                  = sc.calc.indexed_keys;
local school_keys                                   = indexed_keys.school;


local gcd_max                                       = sc.mechanics.gcd;
local gcd_min                                       = sc.mechanics.gcd_min;
local gcd_min_modified                              = sc.mechanics.gcd_min_modified;
local haste_reduces_gcd                             = sc.mechanics.haste_reduces_gcd;
local gcd_uses_cast_haste                           = sc.mechanics.gcd_uses_cast_haste;
local scripts                                       = sc.scripts;
local stats_glance                                  = sc.mechanics.stats_glance;
local caster_coef_multiplier                        = sc.mechanics.caster_coef_multiplier;
local client_spell_res                              = sc.mechanics.client_spell_res;

--------------------------------------------------------------------------------
local calc = sc.calc;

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
local dmg_class_flags           = bit_bor(comp_flags.melee_dmg_class, comp_flags.ranged_dmg_class);

local function attack_table(comp)
    return bit_band(comp.flags, dmg_class_flags) ~= 0 or
        (comp.school1 == schools.physical and bit_band(comp.flags, comp_flags.no_attack) == 0);
end

local function ranged_attack(comp, spell)
    return bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0 or
        bit_band(comp.flags, comp_flags.ranged_dmg_class) ~= 0;
end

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
    local ranged_slot = bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0;
    if comp.school1 ~= schools.physical and not ranged_slot and
        bit_band(comp.flags, dmg_class_flags) == 0 then
        return 0, nil;
    end
    if not ranged_slot and bit_band(comp.flags, comp_flags.ranged_dmg_class) ~= 0 then
        -- no weapon involved, the server takes the level's max skill
        return loadout.lvl * 5, loadout.lvl * 5, nil;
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

    if bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0 or attack_table(comp) then

        if comp.school1 ~= schools.physical then
            crit = crit + effects.by_school.crit[comp.school1] +
                effects.by_school.crit_forced[comp.school1];
        end
        if ranged_attack(comp, spell) then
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
        bit_band(spell.flags, spell_flags.requires_ranged_slot) ~= 0 or
        bit_band(comp.flags, dmg_class_flags) ~= 0 then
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
-- the target's dodge and parry taken off by the attacker's effects, all of it when the ability can not have the result
function avoid_parts.dodge_effects(spell, effects)
    if (effects.ability.ignore_dodge[spell.base_id] or 0) ~= 0 then
        return 1.0;
    end
    return -effects.raw.target_dodge;
end
function avoid_parts.parry_effects(spell, effects)
    if (effects.ability.ignore_parry[spell.base_id] or 0) ~= 0 then
        return 1.0;
    end
    return -effects.raw.target_parry;
end

local function stats_hit(res_mitigation, attack_skill, attack_subclass, bid, comp, spell, loadout, effects, eval_flags)

    if bit_band(spell.flags, heal_or_absorb_flags) ~= 0 then
        return 0.0, 0, 0;
    end

    local hit_extra = effects.ability.hit[bid] or 0.0;

    if attack_table(comp) then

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
        if ranged_attack(comp, spell) then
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
        if bit_band(spell.flags, spell_flags.binary) ~= 0 or bit_band(comp.flags, unmitigated_comp_flags) ~= 0 then
            res_mitigation = 0.0;
        end
        return miss, hit_extra, res_mitigation;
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
    if not attack_table(comp) or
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
    if bit_band(loadout.flags, loadout_flags.target_pvp) ~= 0 or (effects.ability.ignore_block[spell.base_id] or 0) ~= 0 then
        block = 0.0;
        block_amount = 0.0;
    end
    block = block + effects.raw.target_block;
    if bit_band(comp.flags, comp_flags.applies_ranged) ~= 0 or ranged_attack(comp, spell) then
        dodge = 0.0;
        parry = 0.0;
    end

    local expertise_reduction = avoid_parts.expertise(comp, loadout, effects);

    dodge = dodge - expertise_reduction + effects.raw.target_dodge;
    parry = parry - expertise_reduction + effects.raw.target_parry;
    local bid = spell.base_id;
    if (effects.ability.ignore_dodge[bid] or 0) ~= 0 then
        dodge = 0.0;
    end
    if (effects.ability.ignore_parry[bid] or 0) ~= 0 then
        parry = 0.0;
    end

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

-- cast time and global cooldown before the cast time scripts, buff: effects (empty_effects shape) added on top
local function cast_time_and_gcd(stats, bid, comp, spell, loadout, effects, buff)

    local gcd_flat = effects.ability.gcd_flat[bid] or 0.0;
    local gcd_mod = effects.ability.gcd[bid] or 0.0;
    if buff then
        gcd_flat = gcd_flat + (buff.ability.gcd_flat[bid] or 0.0);
        gcd_mod = gcd_mod + (buff.ability.gcd[bid] or 0.0);
    end

    local gcd_base = math_min(spell.gcd, gcd_max);
    local gcd = (gcd_base + gcd_flat) * (1.0 + gcd_mod);
    -- the floor holds back haste, a modifier of the global cooldown can go below it
    local gcd_floor = gcd_min;
    if gcd < gcd_base then
        gcd_floor = math_max(gcd_min_modified, math_min(gcd_min, gcd));
    end

    local spell_haste_mul_from_rating = 1.0 +
        0.01*(loadout.spell_haste_rating+effects.raw.spell_haste_rating_flat)/
            (loadout.cr_scaling * cr_weights[CR_HASTE_SPELL]);

    local hasted = comp.school1 ~= schools.physical or bit_band(comp.flags, comp_flags.no_attack) ~= 0;
    local cast_haste;
    if hasted then
        cast_haste = effects.mul.raw.cast_haste * (effects.mul.ability.cast_haste[bid] or 1);
        if buff then
            cast_haste = cast_haste * buff.mul.raw.cast_haste * (buff.mul.ability.cast_haste[bid] or 1);
        end
        if haste_reduces_gcd then
            if gcd_uses_cast_haste then
                gcd = gcd/(cast_haste * spell_haste_mul_from_rating);
            else
                gcd = gcd/spell_haste_mul_from_rating;
            end
        end
        gcd = math_max(gcd_floor, gcd);
    end

    local cast_time;
    if bit_band(spell.flags, spell_flags.instant) ~= 0 then
        cast_time = gcd;
    elseif bit_band(spell.flags, spell_flags.channel) ~= 0 then
        -- dur_ot already haste improved
        cast_time = stats.dur_ot;
    else

        local cast_mod = effects.ability.cast_mod[bid] or 0.0;
        local cast_mod_flat = effects.ability.cast_mod_flat[bid] or 0.0;
        if buff then
            cast_mod = cast_mod + (buff.ability.cast_mod[bid] or 0.0);
            cast_mod_flat = cast_mod_flat + (buff.ability.cast_mod_flat[bid] or 0.0);
        end
        cast_time = (1.0 + cast_mod) * (spell.cast_time + cast_mod_flat + stats.extra_cast_time_flat);

        if hasted then
            cast_time = cast_time/(cast_haste * spell_haste_mul_from_rating);
        end
    end

    if bit_band(spell.flags, spell_flags.channel) == 0 then

        if config.settings.general_proc_buffs == config.proc_buffs.averaged then
            cast_time = (1.0 - stats.becomes_instant_p) * cast_time +
                stats.becomes_instant_p * gcd;
        end
    elseif bit_band(spell.flags, spell_flags.binary) ~= 0 then
        -- channeled binary spells will either miss on the entire cast or fully hit
        -- thus expected cast time changes with hit chance with misses only taking up one gcd
        cast_time = cast_time * (1.0 - stats.miss_ot) + gcd * stats.miss_ot;
    end
    return cast_time, gcd;
end

-- Execution time of spell
local function stats_cast_time(stats, bid, comp, spell, loadout, effects, eval_flags)

    if bit_band(spell.flags, spell_flags.uses_attack_speed) ~= 0 then
        local cast_time;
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

    local cast_time, gcd = cast_time_and_gcd(stats, bid, comp, spell, loadout, effects);
    if scripts.cast_time[spell] then
        stats.cast_time, stats.gcd = cast_time, gcd;
        scripts.run(scripts.cast_time[spell], stats, spell, loadout, effects, eval_flags);
        cast_time, gcd = stats.cast_time, stats.gcd;
    end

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

    if config.settings.general_proc_buffs == config.proc_buffs.averaged then
        cost = cost * (1.0 - (stats.clearcast_p or 0.0));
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
    elseif stats.refunded_on_fail ~= 0 then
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

        on_hit.add_procs(stats, spell, loadout, effects, eval_flags);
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

local function post_process_stats(comp, spell, stats, loadout, effects)

    if bit_band(comp.flags, comp_flags.heal_to_full) ~= 0 then
        stats.spell_mod = 1.0;
        stats.spell_mod_ot = 1.0;
        stats.effect_mod = 1.0;
        stats.effect_mod_ot = 1.0;
        stats.effect_mod_flat = 0.0;
        stats.effect_mod_ot_flat = 0.0;
        stats.base_mod = 1.0;
        stats.base_mod_ot = 1.0;
        stats.crit = 0.0;
        stats.hit_normal = stats.hit;

        local amount = (1.0 - loadout.friendly_hp_perc) * loadout.friendly_hp_max;
        stats.base_mod_flat = amount;
        stats.base_mod_ot_flat = amount;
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

-- generalized spell handling that may be applied
local function reset_spell_terms(stats)
    stats.clearcast_p = 0.0;
    stats.becomes_instant_p = 0.0; -- spell is instant with probability
    stats.extra_cast_time_flat = 0.0;
    stats.resource_refund = 0.0;
    stats.resource_refund_mul_crit = 0.0; -- resource refunded to be multiplied by crit
    stats.resource_refund_mul_hit = 0.0; -- resource refunded to be multiplied by hit
    stats.refunded_on_fail = 0.0; -- share of the cost back when it fails to hit
    stats.rage_from_damage_mod = 0.0; -- on top of the effect of the same name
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

    reset_spell_terms(stats);

    if bit_band(anycomp.flags, comp_flags.jump_amp_as_per_extra_power) ~= 0 then
        stats.extra_power = math_max(loadout.resources[spell.power_type] - stats.cost_actual, 0);
        stats.effect_mod_flat = stats.effect_mod_flat + anycomp.jump_amp*stats.extra_power;
    else
        stats.extra_power = nil;
    end

    if scripts.modifiers[spell] then
        scripts.run(scripts.modifiers[spell], stats, spell, loadout, effects, eval_flags);
    end
    if config.settings.general_on_hit_procs and bit_band(eval_flags, evaluation_flags.no_on_hit_procs) == 0 then
        on_hit.ability_procs(stats, spell, loadout, effects, eval_flags);
    end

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
    if scripts.crit[spell] then
        scripts.run(scripts.crit[spell], stats, spell, loadout, effects, eval_flags);
    end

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

    if scripts.cost[spell] then
        scripts.run(scripts.cost[spell], stats, spell, loadout, effects, eval_flags);
    end

    stats.cost = stats_avg_cost(stats.cost_actual, stats, bid, spell, loadout, effects);

    if stats.cast_time == 0 then
        stats.cost_per_sec = math.huge;
    else
        stats.cost_per_sec = stats.cost / stats.cast_time;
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
        t.melee = attack_table(comp);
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
        t.dodge_effects = avoid_parts.dodge_effects(spell, effects);
        t.parry_base = avoid_parts.parry(loadout);
        t.parry_effects = avoid_parts.parry_effects(spell, effects);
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

calc.evaluation_flags                   = evaluation_flags;
calc.stats_for_spell                    = stats_for_spell;
calc.reset_spell_terms                  = reset_spell_terms;
calc.on_hit                             = on_hit;
calc.heal_or_absorb_flags               = heal_or_absorb_flags;
calc.finishing_move_flags               = finishing_move_flags;
calc.mandatory_flags_by_spell           = mandatory_flags_by_spell;
calc.mh_weapon                          = mh_weapon;
calc.caster_phys_mod                    = caster_phys_mod;
calc.stats_attack_skill                 = stats_attack_skill;
calc.stats_hit                          = stats_hit;
calc.stats_threat_mod                   = stats_threat_mod;
calc.stats_avoidances                   = stats_avoidances;
calc.creature_flat                      = creature_flat;
calc.stats_scaling_value                = stats_scaling_value;
calc.stats_sp                           = stats_sp;
calc.armor_dr_calc                      = armor_dr_calc;
calc.mh_swing_time                      = mh_swing_time;
calc.oh_swing_time                      = oh_swing_time;
calc.ranged_swing_time                  = ranged_swing_time;
calc.per_swing_chance                   = per_swing_chance;
calc.stats_cast_time                    = stats_cast_time;
calc.cast_time_and_gcd                  = cast_time_and_gcd;
calc.stats_cost                         = stats_cost;
calc.stats_avg_cost                     = stats_avg_cost;
