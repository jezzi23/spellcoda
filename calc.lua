local _, sc = ...;

local attr                                          = sc.attr;
local spells                                        = sc.spells;
local schools                                       = sc.schools;
local class                                         = sc.class;
local classes                                       = sc.classes;
local powers                                        = sc.powers;
local spell_flags                                   = sc.spell_flags;
local comp_flags                                    = sc.comp_flags;
local class_buffs                                   = sc.class_buffs;
local auto_attack_spell_id                          = sc.auto_attack_spell_id;
local auto_wand_spell_id                            = sc.auto_wand_spell_id;

local spell_cost                                    = sc.utils.spell_cost;
local spell_cast_time                               = sc.utils.spell_cast_time;
local spell_lname                                   = sc.utils.spell_lname;
local highest_learned_rank                          = sc.utils.highest_learned_rank;
local dummy                                         = sc.utils.dummy;
local combat_ratings                                = sc.utils.combat_ratings;

local bit_band                                      = bit.band;
local bit_bor                                       = bit.bor;
local bit_bnot                                      = bit.bnot;
local bit_lshift                                    = bit.lshift;
local math_min                                      = math.min;
local math_max                                      = math.max;
local math_ceil                                     = math.ceil;

local config                                        = sc.config;

local loadout_read_id                               = sc.loadouts.loadout_read_id;
local apply_effect                                  = sc.loadouts.apply_effect;
local loadout_changes                               = sc.loadouts.loadout_changes;


local dps_per_ap                                    = sc.scaling.dps_per_ap;
local spirit_mana_regen                             = sc.utils.spirit_mana_regen;
local cr_weights                                    = sc.scaling.cr_weights;

local effect_flags                                  = sc.calc.effect_flags;
local add_extra_effect                              = sc.calc.add_extra_effect;
local add_extra_effect_own                          = sc.calc.add_extra_effect_own;
local indexed_keys                                  = sc.calc.indexed_keys;

local talent_pts                                    = sc.talents.talent_pts;
local talent_idx                                    = sc.talent_idx;

local scripts                                       = sc.scripts;
local client_changing_reads                         = sc.mechanics.client_changing_reads;

--------------------------------------------------------------------------------
local calc = sc.calc;

local evaluation_flags                              = calc.evaluation_flags;
local stats_for_spell                               = calc.stats_for_spell;
local reset_spell_terms                             = calc.reset_spell_terms;
local on_hit                                        = calc.on_hit;
local finishing_move_flags                          = calc.finishing_move_flags;
local mandatory_flags_by_spell                      = calc.mandatory_flags_by_spell;
local mh_weapon                                     = calc.mh_weapon;
local stats_attack_skill                            = calc.stats_attack_skill;
local stats_hit                                     = calc.stats_hit;
local stats_threat_mod                              = calc.stats_threat_mod;
local stats_avoidances                              = calc.stats_avoidances;
local creature_flat                                 = calc.creature_flat;
local stats_scaling_value                           = calc.stats_scaling_value;
local stats_sp                                      = calc.stats_sp;
local armor_dr_calc                                 = calc.armor_dr_calc;
local mh_swing_time                                 = calc.mh_swing_time;
local oh_swing_time                                 = calc.oh_swing_time;
local ranged_swing_time                             = calc.ranged_swing_time;
local per_swing_chance                              = calc.per_swing_chance;
local stats_cast_time                               = calc.stats_cast_time;
local stats_cost                                    = calc.stats_cost;
local stats_avg_cost                                = calc.stats_avg_cost;
local CR_HASTE_SPELL                                = combat_ratings.CR_HASTE_SPELL;

local info_buffer = {};
local stats_buffer = { becomes_instant_p = 0, extra_cast_time_flat = 0 };

local secondary_info = {};
local secondary_stats = {};

local fight_types   = {
    repeated_casts = 1,
    cast_until_oom = 2
};

local dual_wield_flags          = bit_bor(comp_flags.applies_mh, comp_flags.applies_oh);
local isolate_hand_flags        = bit_bor(evaluation_flags.isolate_mh, evaluation_flags.isolate_oh);
local flat_effect_flags         = bit_bor(effect_flags.use_flat, effect_flags.add_flat);

local spell_stats_info;
local spell_view;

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

function on_hit.add_procs(stats, spell, loadout, effects, eval_flags)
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

-- procs of abilities that also cast their spell on the target, ability base id -> proc ids
on_hit.by_ability = {};
for id, proc in pairs(sc.procs) do
    for bid in pairs(proc.abilities or {}) do
        on_hit.by_ability[bid] = on_hit.by_ability[bid] or {};
        table.insert(on_hit.by_ability[bid], id);
    end
end
for _, ids in pairs(on_hit.by_ability) do
    table.sort(ids);
end
on_hit.cast_entry, on_hit.cast_info, on_hit.cast_stats = {}, {}, {};

function on_hit.ability_procs(stats, spell, loadout, effects, eval_flags)
    local ids = on_hit.by_ability[spell.base_id];
    if not ids then
        return;
    end
    local procs = effects.procs;
    local flags = bit_bor(eval_flags, evaluation_flags.no_on_hit_procs);
    for _, id in ipairs(ids) do
        local n = (procs.any[id] or 0) + (procs.mh[id] or 0) + (procs.oh[id] or 0) + (procs.ranged[id] or 0);
        if n > 0 then
            local proc = sc.procs[id];
            local p = on_hit.chance(proc, id, n, true, on_hit.ctx, effects);
            local cast = sc.proc_spells[proc.spell];
            local desc = spell_lname(id);
            if cast.direct then
                local e = on_hit.cast_entry;
                on_hit.damage_entry(e, proc.spell, loadout, effects, flags);
                if not e.none then
                    add_extra_effect_own(stats, p, desc, e.min, e.max, e.crit_min, e.crit_max, e.hit_normal,
                                         e.crit, e.school, e.targets, e.jumps, e.jump_amp, 1,
                                         effect_flags.scales_with_hit);
                end
            end
            if cast.periodic then
                local info = on_hit.cast_info;
                spell_stats_info(info, on_hit.cast_stats, cast, loadout, effects, flags, proc.spell);
                -- its crits are assumed as likely as the spell's
                local crit_flag = effect_flags.flat_crits;
                if bit_band(cast.periodic.flags, comp_flags.cant_crit) ~= 0 then
                    crit_flag = effect_flags.no_crit;
                end
                add_extra_effect(stats, bit_bor(effect_flags.is_periodic, effect_flags.use_flat, crit_flag), p,
                                 desc, info.ot_min_noncrit_if_hit1, info.ot_ticks1, info.ot_tick_time1);
            end
        end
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
    local periodic_jumps, periodic_jump_amp = stats.periodic_jumps, stats.periodic_jump_amp;
    if not spell.periodic then
        -- added over time effects are on every target of the direct part
        periodic_jumps, periodic_jump_amp = stats.direct_jumps, stats.direct_jump_amp;
    end
    if periodic_jumps then
        if (periodic_jump_amp ~= 1.0) then
            local jmp_sum = 0;
            for i = 1, periodic_jumps do
                local jmp_effect = 1;
                for _ = 1, i do
                    jmp_effect = jmp_effect * periodic_jump_amp;
                end
                jmp_sum = jmp_sum + jmp_effect;
            end
            add_expectation_ot_st(info, jmp_sum);
        else
            add_expectation_ot_st(info, periodic_jumps);
        end
    end
    if scripts.result[spell] then
        scripts.run(scripts.result[spell], stats, spell, loadout, effects, eval_flags, info);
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
        -- the swing costs nothing, so its refunds are rage gained
        info.power_per_swing = sc.mechanics.client_white_swing_rage(stats, dmg, wpn_speed, oh, loadout, effects) *
            (1.0 + effects.raw.rage_from_damage_mod + stats.rage_from_damage_mod) + stats.cost_refund;
        info.power_per_sec = 0;
        if stats.cast_time ~= 0 then
            info.power_per_sec = info.power_per_swing / stats.cast_time;
        end
    elseif spell.base_id == auto_attack_spell_id and stats.cost_refund ~= 0 then
        -- the swing costs nothing, so its refunds are energy gained
        info.power_per_swing = stats.cost_refund;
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
        if secondary_info.power_per_swing and not info.power_per_swing then
            info.power_per_swing, info.power_per_sec = 0, 0;
        end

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
        info.longest_ot_duration = 0;
        for i = 1, info.num_periodic_effects do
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

-- how many of the player's own aura of each mana regen spell effects has
local regen_pct_auras = {};
for id, spell in pairs(spells) do
    if bit_band(spell.flags, spell_flags.regen_pct) ~= 0 then
        regen_pct_auras[id] = scripts.tracked_buff(id, "player", true, true);
    end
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
        if regen_pct_auras[spell_id](effects) ~= 0 then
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

    reset_spell_terms(stats);
    stats.dur_ot = 0;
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

    if avg_dmg_taken_multiplier <= 0 then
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
        info.effect_until_oom = nil;
        info.mana = nil;
    else
        cast_until_oom(info, spells[spell_id], stats, loadout, effects, false, 0);
    end
end

-- how many of the player's own aura of each buff alias effects has
local alias_buffs = {};
for id, spell in pairs(spells) do
    if bit_band(spell.flags, spell_flags.alias) ~= 0 and class_buffs[id] and not spell.alias_comps then
        alias_buffs[id] = scripts.tracked_buff(id, "player", true, true);
    end
end

-- vanilla baseline
local function eval_buff_alias(alias_info, info, stats, spell, loadout, effects, eval_flags, spell_id)
    for _, v in pairs(expectation_variations) do
        info[v] = 0;
    end
    info.num_periodic_effects = 0;
    info.num_direct_effects = 0;

    local auras = class_buffs[spell_id];
    local alias_id = spell.alias;
    local active = alias_buffs[spell_id](effects) ~= 0;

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

-- Shoot as a spell of each school, the equipped wand has the school and not the spell
local wand_shots = {};
if spells[auto_wand_spell_id] then
    for _, school in pairs(schools) do
        local shot = {};
        for k, v in pairs(spells[auto_wand_spell_id]) do
            shot[k] = v;
        end
        shot.direct = {};
        for k, v in pairs(spells[auto_wand_spell_id].direct) do
            shot.direct[k] = v;
        end
        shot.direct.school1 = school;
        wand_shots[school] = shot;
    end
end

-- per source alias, its key in effects.scripted and each source aura's view in alias_comps order; the key any counts
-- the sources of every alias, so the list is skipped while none is up
local source_auras = {};
for spell, views in pairs(source_alias_views) do
    local heal = bit_band(spell.flags, spell_flags.heal) ~= 0;
    local sources = { unit = heal and "friendly" or "player", any = "alias_source" };
    for _, base_id in ipairs(spell.alias_comps) do
        for _, id in ipairs(sc.rank_seqs[base_id] or { base_id }) do
            local view = views[id] or views.none;
            if view then
                scripts.track_buff(id, sources.unit, not heal, true, sources.any);
                sources[#sources + 1] = scripts.track_buff(id, sources.unit, not heal, true);
                sources[#sources + 1] = view;
            end
        end
    end
    source_auras[spell] = sources;
end

-- the spell as it is evaluated: a source alias through its source, Shoot with the wand's school
spell_view = function(spell, loadout, effects)
    if spell.base_id == auto_wand_spell_id then
        return wand_shots[effects.raw.wpn_school_ranged] or wand_shots[schools.physical];
    end
    local views = source_alias_views[spell];
    if not views then
        return spell;
    end
    local sources = source_auras[spell];
    local counts = effects.scripted[sources.unit];
    if (counts[sources.any] or 0) ~= 0 then
        for i = 1, #sources, 2 do
            if (counts[sources[i]] or 0) ~= 0 then
                return sources[i + 1];
            end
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
    spell = spell_view(spell, loadout, effects);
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
    reads = bit_bor(reads, scripts.changing_reads(spell, effects));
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

calc.fight_types                        = fight_types;
calc.spell_info                         = spell_info;
calc.cast_until_oom                     = cast_until_oom;
calc.resource_regen_info                = resource_regen_info;
calc.only_threat_info                   = only_threat_info;
calc.calc_spell_eval                    = calc_spell_eval;
calc.spell_cost_actual                  = spell_cost_actual;
calc.spell_changing_reads               = spell_changing_reads;
calc.spell_view                         = spell_view;
calc.calc_spell_threat                  = calc_spell_threat;
calc.calc_spell_resource_regen          = calc_spell_resource_regen;
calc.calc_effective_hp                  = calc_effective_hp;
calc.calc_spell_dummy_cast_until_oom    = calc_spell_dummy_cast_until_oom;
calc.spell_stats_info                   = spell_stats_info;
calc.effective_hp_info                  = effective_hp_info;

sc.calc                                 = calc;
