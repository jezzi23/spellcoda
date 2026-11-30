
local _, sc = ...;

local classes               = sc.classes;
local class                 = sc.class;

local combat_ratings        = sc.utils.combat_ratings;
---------------------------------------------------------------------------------------------------
local scaling = {};

local dps_per_ap = 1/14;
local mana_per_int = 15;
local hp_per_stam = 10;
local armor_per_agi = 2;
local block_value_per_str = 0.05;

-- src: in game GetManaRegen probes
local mana_regen_base = ({
    PRIEST = 6.25, MAGE = 6.25, DRUID = 7.5, SHAMAN = 7.5, PALADIN = 7.5, HUNTER = 7.5, WARLOCK = 7.5,
})[class] or 0;

if class == classes.warrior then
    sc.ap_per_str = 2;
    sc.ap_per_agi = 0;
    sc.rap_per_agi = 1;
elseif class == classes.paladin then
    sc.ap_per_str = 2;
    sc.ap_per_agi = 0;
    sc.rap_per_agi = 0;
elseif class == classes.hunter then
    sc.ap_per_str = 1;
    sc.ap_per_agi = 1;
    sc.rap_per_agi = 2;
elseif class == classes.rogue then
    sc.ap_per_str = 1;
    sc.ap_per_agi = 1;
    sc.rap_per_agi = 1;
elseif class == classes.priest then
    sc.ap_per_str = 1;
    sc.ap_per_agi = 0;
    sc.rap_per_agi = 0;
elseif class == classes.shaman then
    sc.ap_per_str = 2;
    sc.ap_per_agi = 0;
    sc.rap_per_agi = 0;
elseif class == classes.mage then
    sc.ap_per_str = 1;
    sc.ap_per_agi = 0;
    sc.rap_per_agi = 0;
elseif class == classes.warlock then
    sc.ap_per_str = 1;
    sc.ap_per_agi = 0;
    sc.rap_per_agi = 0;
elseif class == classes.druid then
    sc.ap_per_str = 2;
    sc.ap_per_agi = 0;
    sc.rap_per_agi = 0;
    sc.cat_form_ap_per_agi = 1;
end

-- combat rating weights are multiplied by the general combat rating level scaling formula
local cr_weights = {
    -- in vanilla we treat this as 1:1 for generality
    [combat_ratings.CR_DEFENSE_SKILL]                  = 1,
    [combat_ratings.CR_BLOCK]                          = 1,
    [combat_ratings.CR_DODGE]                          = 1,
    [combat_ratings.CR_PARRY]                          = 1,
    [combat_ratings.CR_HIT_MELEE]                      = 1,
    [combat_ratings.CR_HIT_RANGED]                     = 1,
    [combat_ratings.CR_CRIT_MELEE]                     = 1,
    [combat_ratings.CR_CRIT_RANGED]                    = 1,
    [combat_ratings.CR_HASTE_MELEE]                    = 1,
    [combat_ratings.CR_HASTE_RANGED]                   = 1,
    [combat_ratings.CR_EXPERTISE]                      = 1,

    [combat_ratings.CR_HIT_SPELL]                      = 1,
    [combat_ratings.CR_CRIT_SPELL]                     = 1,
    [combat_ratings.CR_HASTE_SPELL]                    = 1,

    [combat_ratings.CR_RESILIENCE_CRIT_TAKEN]          = 1,
    [combat_ratings.CR_RESILIENCE_PLAYER_DAMAGE_TAKEN] = 1,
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

