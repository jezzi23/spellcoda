
local _, sc = ...;

local class                 = sc.class;

local combat_ratings        = sc.utils.combat_ratings;
---------------------------------------------------------------------------------------------------
local scaling = {};

local dps_per_ap = 1/14;
local mana_per_int = 15;
local hp_per_stam = 10;
local armor_per_agi = 2;
local block_value_per_str = 0.05;

-- src: in game GetManaRegen probes, the client has no spirit regen table: Vanilla's values
local mana_regen = ({
    PRIEST = {6.25, 0.125}, MAGE = {6.25, 0.125},
    DRUID = {7.5, 0.1}, SHAMAN = {7.5, 0.1}, PALADIN = {7.5, 0.1}, HUNTER = {7.5, 0.1}, WARLOCK = {7.5, 0.1},
})[class];
local mana_regen_base = 0;
if mana_regen then
    mana_regen_base = mana_regen[1];
    sc.mana_regen_per_spirit_by_lvl = {};
    for lvl = 1, sc.max_lvl do
        sc.mana_regen_per_spirit_by_lvl[lvl] = mana_regen[2];
    end
end


-- combat rating weights are multiplied by the general combat rating level scaling formula
local cr_weights = {
    [combat_ratings.CR_DEFENSE_SKILL]                  = 1,
    [combat_ratings.CR_BLOCK]                          = 5,
    [combat_ratings.CR_DODGE]                          = 12,
    [combat_ratings.CR_PARRY]                          = 15,
    [combat_ratings.CR_HIT_MELEE]                      = 10,
    [combat_ratings.CR_HIT_RANGED]                     = 10,
    [combat_ratings.CR_CRIT_MELEE]                     = 14,
    [combat_ratings.CR_CRIT_RANGED]                    = 14,
    [combat_ratings.CR_HASTE_MELEE]                    = 10,
    [combat_ratings.CR_HASTE_RANGED]                   = 10,
    [combat_ratings.CR_EXPERTISE]                      = 2.5,

    [combat_ratings.CR_HIT_SPELL]                      = 10,
    [combat_ratings.CR_CRIT_SPELL]                     = 14,
    [combat_ratings.CR_HASTE_SPELL]                    = 10,

    [combat_ratings.CR_RESILIENCE_CRIT_TAKEN]          = 25,
    [combat_ratings.CR_RESILIENCE_PLAYER_DAMAGE_TAKEN] = 11.36363636,
};

scaling.dps_per_ap                       = dps_per_ap;
scaling.mana_regen_base                  = mana_regen_base;
scaling.mana_regen_cap_per_spirit        = 0.25;
scaling.mana_per_int                     = mana_per_int;
scaling.hp_per_stam                      = hp_per_stam;
scaling.armor_per_agi                    = armor_per_agi;
scaling.block_value_per_str              = block_value_per_str;
scaling.cr_weights                       = cr_weights;

sc.scaling = scaling;

