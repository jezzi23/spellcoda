local _, sc = ...;

local auto_attack_spell_id                          = sc.auto_attack_spell_id;

---------------------------------------------------------------------------------------------------
local mechanics = {};
-- TBC specific behaviour uncompatible with other version

mechanics.gcd = 1.5;
mechanics.gcd_min = 1.0;
mechanics.gcd_min_modified = 1.0;
mechanics.haste_reduces_gcd = true;
mechanics.gcd_uses_cast_haste = false;
mechanics.deep_wounds_sheet_damage = true;

local function stats_glance(stats, bid, loadout)
    if bid ~= auto_attack_spell_id then
        return 0.0, 0.0, 0.0;
    end
    local glance_p = 0.06 + (loadout.target_lvl*5-stats.attack_skill)*0.012;
    local glance_min, glance_max;
    if loadout.target_lvl*5-stats.attack_skill >= 11 then
        glance_min =
            math.max(0.01, math.min(0.91, 1.4 - 0.05*(loadout.target_defense-loadout.lvl*5)))
        glance_max =
            math.max(0.2, math.min(0.99, 1.3 - 0.03*(loadout.target_defense-loadout.lvl*5)))
    else
        glance_min =
            math.max(0.01, math.min(0.91, 1.3 - 0.05*(loadout.target_defense-loadout.lvl*5)))
        glance_max =
            math.max(0.2, math.min(0.99, 1.2 - 0.03*(loadout.target_defense-loadout.lvl*5)))
    end

    return math.max(0.0, math.min(1.0, glance_p)), glance_min, glance_max;
end

local function caster_coef_multiplier(slvl, mlvl, clvl)
    local mod = math.min(1, (slvl + 11)/clvl);
    return mod;
end

-- loadout_changes bits the mechanics in this file read for a spell
local function changing_reads(spell, effects)
    return 0;
end

-- rage from dealing damage, 3.75 d / c + 1.75 x weapon speed (off hand 0.875, x2 on crits), patch 2.0.10,
-- c = 274.7 at 70, dodged and parried swings count as hits, unconfirmed (wowsims tbc)
local function white_swing_rage(stats, dmg, wpn_speed, oh, loadout, effects)
    local lvl = loadout.lvl;
    local hit_factor = 1.75;
    if oh then
        hit_factor = 0.875;
    end
    local avoided = stats.dodge + stats.parry;
    if stats.hit > 0 then
        dmg = dmg + avoided * dmg / stats.hit;
    end
    local rage = 3.75 * dmg / (0.0091107836 * lvl * lvl + 3.225598133 * lvl + 4.2652911)
        + hit_factor * wpn_speed * (stats.hit + stats.crit + avoided);
    return rage;
end

--------------------------------------------------------------------------------
mechanics.stats_glance                      = stats_glance;
mechanics.caster_coef_multiplier            = caster_coef_multiplier;
mechanics.client_changing_reads             = changing_reads;
mechanics.client_white_swing_rage           = white_swing_rage;

sc.mechanics = mechanics;

