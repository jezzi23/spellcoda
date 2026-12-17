local _, sc = ...;

local auto_attack_spell_id                          = sc.auto_attack_spell_id;

---------------------------------------------------------------------------------------------------
local mechanics = {};
-- Vanilla specific behaviour uncompatible with other version
mechanics.gcd = 1.5;
mechanics.gcd_min = 1.5;
-- what modifiers of the global cooldown can take it down to, unconfirmed: the data's modifiers go from 1.5 to 1.0 at most
mechanics.gcd_min_modified = 1.0;
mechanics.haste_reduces_gcd = true;
mechanics.gcd_uses_cast_haste = false;
mechanics.deep_wounds_sheet_damage = true;
mechanics.ignite_double_dips = true;

local function stats_glance(stats, bid, loadout)
    if bid ~= auto_attack_spell_id then
        return 0.0, 0.0, 0.0;
    end
    local glance_p = 0.1 + (loadout.target_lvl*5 - math.min(loadout.lvl*5, stats.attack_skill)) * 0.02;
    local glance_min =
        math.max(0.01, math.min(0.91, 1.3 - 0.05*(loadout.target_defense-stats.attack_skill)))
    local glance_max =
        math.max(0.2, math.min(0.99, 1.3 - 0.03*(loadout.target_defense-stats.attack_skill)))

    return math.max(0.0, math.min(1.0, glance_p)), glance_min, glance_max;
end

local function caster_coef_multiplier(slvl, mlvl, clvl)
    return 1;
end

-- loadout_changes bits the mechanics in this file read for a spell
local function changing_reads(spell, effects)
    return 0;
end

-- rage from dealing damage, 7.5 d / c, unconfirmed (warrior compendium from a blue post, wowsims classic, WarriorSim)
local function white_swing_rage(stats, dmg, wpn_speed, oh, loadout, effects)
    local lvl = loadout.lvl;
    if stats.hit > 0 then
        -- unconfirmed, dodged and parried swings give 75% of a hit's rage (WarriorSim, ClassicSim)
        dmg = dmg + 0.75 * (stats.dodge + stats.parry) * dmg / stats.hit;
    end
    return 7.5 * dmg / (0.0091107836 * lvl * lvl + 3.225598133 * lvl + 4.2652911);
end

--------------------------------------------------------------------------------
mechanics.stats_glance                      = stats_glance;
mechanics.caster_coef_multiplier            = caster_coef_multiplier;
mechanics.client_changing_reads             = changing_reads;
mechanics.client_white_swing_rage           = white_swing_rage;

sc.mechanics = mechanics;

