-- Manual overrides, additions or removals to generated data goes in here
-- Things that:
--     * are not available in parsed client data
--     * fixes problematic generated data
--     * removes unwanted behaviour 
--     * introduces new dummy behaviour
local _, sc = ...;

local attr                          = sc.attr;
local spells                        = sc.spells;
local spids                         = sc.spids;
local spell_flags                   = sc.spell_flags;
local comp_flags                    = sc.comp_flags;
local rank_seqs                     = sc.rank_seqs;
local talent_ranks                  = sc.talent_ranks;
local talent_idx                    = sc.talent_idx;
local lookups                       = sc.lookups;

local add_threat_flat_by_rank       = sc.utils.add_threat_flat_by_rank;
local add_threat_mod_all_ranks      = sc.utils.add_threat_mod_all_ranks;
---------------------------------------------------------------------------------------------------

spids.curse_of_agony = spids.bane_of_agony;


sc.dual_wield_class =
    sc.class == sc.classes.warrior or
    sc.class == sc.classes.rogue;

-- classes whose overlay heals follow a friendly mouseover
sc.friendly_mouseover_healer =
    sc.class == sc.classes.priest or
    sc.class == sc.classes.druid or
    sc.class == sc.classes.paladin or
    sc.class == sc.classes.shaman or
    (sc.class == sc.classes.mage and bit.band(sc.game_mode, sc.game_modes.season_of_discovery) ~= 0);

-- Preparation, battleground auras are unreadable so its end is never seen
sc.player_buffs[422621] = nil;
sc.class_buffs[422621] = nil;

-- Procs per minute (ppm) of item chance on hit effects, by item id. This data is not available in the client, and
-- is set to 1 ppm (1.5 for extra attacks) as a placeholder. Override it here when a more accurate ppm is known.
for item, ppm in pairs({
    [811]   = 0.8, -- Axe of the Deep Woods
    [871]   = 1.8, -- Flurry Axe
    [11684] = 0.8, -- Ironfoe
    [17068] = 0.8, -- Deathbringer
    [17075] = 0.6, -- Vis'kag the Bloodletter
    [17705] = 1.0, -- Thrash Blade
    [19918] = 4.0, -- Jeklik's Crusher
}) do
    for _, id in pairs(sc.item_procs[item] or {}) do
        local proc = sc.procs[id];
        if proc and not proc.chance then
            proc.ppm = ppm; -- unconfirmed
            proc.assumed = nil;
        end
    end
end

-- partial resist exceptions to the generated dot_resi_pen (spell_res in mechanics.lua)
local function each_periodic(names, fn)
    for _, name in pairs(names) do
        for _, id in pairs(rank_seqs[spids[name]] or {}) do
            if spells[id] and spells[id].periodic then
                fn(spells[id].periodic);
            end
        end
    end
end
-- ticks at the full share
each_periodic({ "mind_flay", "insect_swarm", "devouring_plague", "starshards", "pyroblast" }, function(comp)
    comp.flags = bit.band(comp.flags, bit.bnot(comp_flags.dot_resi_pen));
end);
-- area hits at a tenth
each_periodic({ "flamestrike", "rain_of_fire" }, function(comp)
    comp.flags = bit.bor(comp.flags, comp_flags.dot_resi_pen);
end);
-- no partial resist or bonus
each_periodic({ "hurricane" }, function(comp)
    comp.flags = bit.bor(comp.flags, comp_flags.ignores_mitigation);
end);
-- totems without the caster's Spell Piercing
sc.no_spell_piercing = {};
for _, name in pairs({ "magma_totem", "searing_totem" }) do
    if spids[name] then
        sc.no_spell_piercing[spids[name]] = true;
    end
end

-- Threat data for special abilities needs some fixing

if sc.class == sc.classes.mage then
    for _, v in pairs(rank_seqs[spids.ice_lance]) do
        spells[v].direct.coef = 0.115;
    end

    -- Missile Barrage tick time is a dummy effect
    table.insert(sc.class_buffs[400589], {
        "ability", "extra_tick_time_flat", 0.001*sc.dummy_values.missile_barrage_tick_time_ms, {spids.arcane_missiles}, 0, -1
    });

    -- winter's chill
    table.insert(sc.hostile_buffs[12579], {
        "ability", "coef_mod_flat", 0.01*sc.dummy_values.winters_chill_coef_pct, {spids.cone_of_cold},
        bit.band(sc.hostile_buffs[12579][1][sc.aura_idx_flags], sc.aura_flags.requires_ownership), -1
    });
    -- from the talent text
    sc.aura_info[12579].stack_adds = { spids.frostbolt, spids.ice_lance };
    sc.aura_info[12579].stack_used_by = { spids.cone_of_cold };

    lookups.averaged_procs = {
        12536, -- clearcast
        22008, -- tier 2 instant cast proc
    };

    do
        -- Shatter and ice lance effect
        -- Having generator generate all frozen effects would be a lot of bloat
        -- instead just track it through common mage spells through class_misc value
        local freeze_detection_aura = {"raw", "class_misc", 1, nil, 0, -1};
        local affecters = {"deep_freeze", "frost_nova"};
        for _, v in ipairs(affecters) do
            for _, id in ipairs(rank_seqs[spids[v]]) do
                if not sc.hostile_buffs[id] then
                    sc.hostile_buffs[id] = {};
                end
                table.insert(sc.hostile_buffs[id], freeze_detection_aura);
            end
        end
        sc.hostile_buffs[12494] = sc.hostile_buffs[12494] or {}; -- frostbite
        table.insert(sc.hostile_buffs[12494], freeze_detection_aura);
        if not sc.class_buffs[lookups.fingers_of_frost] then
            sc.class_buffs[lookups.fingers_of_frost] = {};
        end
        table.insert(sc.class_buffs[lookups.fingers_of_frost], freeze_detection_aura);
    end

    do
        -- for fire power
        local flags = bit.bor(sc.aura_flags.requires_ownership, sc.aura_flags.stacks_as_charges);
        local fire_aura = {"raw", "class_misc", sc.utils.class_misc_one(1), nil, flags, -1};
        local ids = {412538, 22959}; -- ignite, fire vulnerability
        for _, v in ipairs({"fireball", "pyroblast"}) do
            for _, id in ipairs(rank_seqs[spids[v]]) do
                table.insert(ids, id);
            end
        end
        for _, id in ipairs(ids) do
            sc.hostile_buffs[id] = sc.hostile_buffs[id] or {};
            table.insert(sc.hostile_buffs[id], fire_aura);
        end
    end

    -- THREAT
    add_threat_flat_by_rank({
        { spids.counterspell, {300} },
        { spids.remove_lesser_curse, {14} },
    });
elseif sc.class == sc.classes.druid then
    -- DISABLE JUNK
    spells[spids.swiftmend].flags = bit.band(spells[spids.swiftmend].flags, bit.bnot(spell_flags.eval));
    for _, v in pairs(rank_seqs[spids.frenzied_regeneration]) do
        spells[v].flags = bit.band(spells[v].flags, bit.bnot(spell_flags.eval));
    end

    -- COEF ADJUSTMENTS
    for _, v in pairs(rank_seqs[spids.lifebloom]) do
        spells[v].periodic.coef = 0.051;
    end
    for _, v in pairs(rank_seqs[spids.thorns]) do
        spells[v].direct.coef = 0.06;
    end
    -- cat has a few spells with AP coef not found in game client
    for _, v in pairs(rank_seqs[spids.ferocious_bite]) do
        spells[v].direct.per_cp_coef_ap = 0.03;
    end
    for _, v in pairs(rank_seqs[spids.rake]) do
        --TODO: Did SOD turbo charge some of these ap scalings?
        spells[v].periodic.coef_ap_min = 0.02;
        --spells[v].periodic.coef_ap = 0.11215;
    end
    for _, v in pairs(rank_seqs[spids.rip]) do
        spells[v].periodic.per_cp_dur = 0.0;

    end
    do
        -- new moonkin passive id unwanted from SOD, no way to detect if this is active or not at runtime
        sc.shapeshift_passives[443359] = nil;

        -- TODO: unclear if vanilla rip should have SoD's rip scaling or not
        for _, v in pairs(rank_seqs[spids.rip]) do
            spells[v].periodic.coef_ap_min = 0.04;
        end
    end

    do
        -- Heart of the wild shapeshift specials hacked in by blizzard as dummies instead of being
        -- added to shapeshift passive effects so needs to be hacked in here too
        -- (without this stat weights would be inaccurate for shapeshifts)

        local cat_passive = sc.shapeshift_passives[3025];
        local new_cat_effect_iid = cat_passive[#cat_passive][sc.aura_idx_iid] + 1;
        cat_passive[#cat_passive + 1] = {"by_attr", "stat_mod", 0.0, {attr.strength,}, 32, new_cat_effect_iid};

        local bear_passive = sc.shapeshift_passives[1178];
        local new_bear_effect_iid = bear_passive[#bear_passive][sc.aura_idx_iid] + 1;
        bear_passive[#bear_passive + 1] = {"by_attr", "stat_mod", 0.0, {attr.stamina,}, 32, new_bear_effect_iid};

        local dire_bear_passive = sc.shapeshift_passives[9635];
        local new_dire_bear_effect_iid = dire_bear_passive[#dire_bear_passive][sc.aura_idx_iid] + 1;
        dire_bear_passive[#dire_bear_passive + 1] = {"by_attr", "stat_mod", 0.0, {attr.stamina,}, 32, new_dire_bear_effect_iid};

        local stamina_curve = sc.dummy_values.heart_of_the_wild_bear_stamina_pct;
        local strength_curve = sc.dummy_values.heart_of_the_wild_cat_strength_pct;

        local effects = sc.talent_effects[lookups.heart_of_the_wild];
        -- add to aura points to our fake new effects
        local iid_next = effects[#effects][sc.aura_idx_iid] + 1;

        effects[#effects + 1] = {"aura_pts_flat", new_cat_effect_iid, 0.0, {3025}, 0, iid_next, 0.01, strength_curve};
        iid_next = iid_next + 1;

        effects[#effects + 1] = {"aura_pts_flat", new_bear_effect_iid, 0.0, {1178}, 0, iid_next, 0.01, stamina_curve};
        iid_next = iid_next + 1;

        effects[#effects + 1] = {"aura_pts_flat", new_dire_bear_effect_iid, 0.0, {9635}, 0, iid_next, 0.01, stamina_curve};
    end

    do
        -- for rend and tear
        local bleed_aura = {"raw", "class_misc", sc.utils.class_misc_one(1), nil, sc.aura_flags.stacks_as_charges, -1};
        sc.unlisted_buffs = {};
        for _, id in ipairs(sc.bleeds) do
            if not sc.hostile_buffs[id] then
                sc.hostile_buffs[id] = {};
                sc.unlisted_buffs[id] = not spells[id];
            end
            table.insert(sc.hostile_buffs[id], bleed_aura);
        end
    end

    do
        -- use class_misc to track forms required for special feral attack power effects
        for _, v in ipairs({
            {spids.moonkin_form,    5}, -- shapeshift idx 5
            {spids.cat_form,        3},
            {spids.bear_form,       1},
            {spids.dire_bear_form,  1},
        }) do

            local spid = v[1];
            local idx = v[2];

            local effects = sc.class_buffs[spid];
            effects[#effects + 1] = {"raw", "class_misc", idx, nil, 0, -1};
        end
    end



    lookups.averaged_procs = {
        16870, -- clearcast
        16886, -- nature's grace
    };

    -- THREAT
    --add_threat_flat_by_rank({
    --    { spids.faerie_fire_feral, {108, 108, 108, 108} },
    --    { spids.faerie_fire, {108, 108, 108, 108} },
    --});
    add_threat_mod_all_ranks({
        {spids.maul, 0.2},
        {spids.swipe, 0.75},
        {spids.primal_bite, 1.1},
    });
    for _, v in pairs(rank_seqs[spids.lacerate]) do
        spells[v].direct.threat_mod = 0.5;
        spells[v].periodic.threat_mod = 1.3;
    end

elseif sc.class == sc.classes.priest then

    --for _, v in pairs(rank_seqs[spids.mana_burn]) do
    --    spells[v].direct.coef = 0.1;
    --end

    -- THREAT
    add_threat_mod_all_ranks({
        {spids.mind_blast, 1.0}
    });

    -- for power in light
    local afflicted_aura = {"raw", "class_misc", 1, nil, sc.aura_flags.requires_ownership, -1};
    for _, v in ipairs({"holy_fire", "shadow_word_pain"}) do
        for _, id in ipairs(rank_seqs[spids[v]]) do
            sc.hostile_buffs[id] = sc.hostile_buffs[id] or {};
            table.insert(sc.hostile_buffs[id], afflicted_aura);
        end
    end
    sc.friendly_buffs[lookups.weakened_soul] = sc.friendly_buffs[lookups.weakened_soul] or {};

    for _, v in pairs(rank_seqs[spids.holy_nova]) do
        spells[v].flags = bit.bor(spells[v].flags, spell_flags.no_threat);
        spells[v].healing_version.flags = bit.bor(spells[v].healing_version.flags, spell_flags.no_threat);
    end

elseif sc.class == sc.classes.shaman then

    lookups.averaged_procs = {
        16246, -- clearcast
    };
    sc.player_buffs[lookups.water_shield] = sc.player_buffs[lookups.water_shield] or {};

    -- THREAT
    add_threat_mod_all_ranks({
        {spids.earth_shock, 1.0}
    });

    for _, v in pairs(rank_seqs[spids.frostbrand_weapon]) do
        spells[v].periodic.ppm = 9; -- unconfirmed
    end

elseif sc.class == sc.classes.warlock then

    -- THREAT
    add_threat_mod_all_ranks({
        {spids.searing_pain, 1.0}
    });

    sc.talent_effects[lookups.improved_life_tap] = {
        {"ability", "effect_mod", 0.0, {spids.life_tap}, 0, -1, 0.01, sc.dummy_values.improved_life_tap_pct},
    };

    -- improved shadow bolt: one debuff for all ranks, with the talent's value
    sc.hostile_buffs[lookups.shadow_vulnerability][1][sc.aura_idx_value] = 0.0;
    sc.talent_effects[17793] = {
        {"aura_pts_flat", 0, 0.0, {lookups.shadow_vulnerability}, 0, -1, 0.01, 83190},
    };

    local siphon_aura = {"raw", "class_misc", 1, nil, sc.aura_flags.requires_ownership, -1};
    for _, v in ipairs({"corruption", "siphon_life", "bane_of_agony"}) do
        for _, id in ipairs(rank_seqs[spids[v]]) do
            sc.hostile_buffs[id] = sc.hostile_buffs[id] or {};
            table.insert(sc.hostile_buffs[id], siphon_aura);
        end
    end

elseif sc.class == sc.classes.rogue then
    -- rogue has a few spells with AP coef not found in game client
    for _, v in pairs(rank_seqs[spids.rupture]) do
        spells[v].periodic.coef_ap_by_cp = {0.01, 0.02, 0.03, 0.03, 0.03}; -- scuffed scaling
        spells[v].periodic.per_cp_dur = 2;
    end
    for _, v in pairs(rank_seqs[spids.eviscerate]) do
        spells[v].direct.per_cp_coef_ap = 0.03;
    end
    for _, v in pairs(rank_seqs[spids.garrote]) do
        spells[v].periodic.coef_ap_min = 0.03;
    end
    -- TODO: between the eyes coef unknown
    --spells[spids.between_the_eyes].direct.per_cp_coef_ap = 0.03;
    for _, v in pairs(rank_seqs[spids.slice_and_dice]) do
        spells[v].periodic.per_cp_dur = 3;
    end

    spells[spids.main_gauche].direct.flags =
        bit.band(spells[spids.main_gauche].direct.flags, bit.bnot(comp_flags.applies_mh));


elseif sc.class == sc.classes.paladin then

    sc.friendly_buffs[spids.oath_of_light] = sc.friendly_buffs[spids.oath_of_light] or {};

    if spids.shield_of_righteousness and spells[spids.shield_of_righteousness] then
        spells[spids.shield_of_righteousness].direct.coef = 2.2; -- unconfirmed
        spells[spids.shield_of_righteousness].direct.coef_block_value = true;
    end
    for _, v in pairs(rank_seqs[spids.retribution_aura]) do
        spells[v].direct.coef = 0.06;
    end

    -- THREAT
    add_threat_flat_by_rank({
        { spids.cleanse, {40} },
    });

    for _, v in pairs(rank_seqs[spids.seal_of_command]) do
        spells[v].periodic.ppm = 7; -- unconfirmed
    end
    for _, seal in ipairs({spids.seal_of_light, spids.seal_of_wisdom}) do
        for _, v in pairs(rank_seqs[seal]) do
            spells[v].periodic.ppm = 15; -- unconfirmed
        end
    end
    -- per hit penalty of Seal of the Crusader is not in client data, assumed to cancel its attack speed
    for _, v in pairs(rank_seqs[spids.seal_of_the_crusader]) do
        for _, aura in ipairs(sc.class_buffs[v]) do
            if aura[sc.aura_idx_effect] == "melee_haste" then
                table.insert(sc.class_buffs[v], {
                    "ability", "effect_mod", 1/(1 + aura[sc.aura_idx_value]) - 1, {sc.auto_attack_spell_id}, 0, -1
                }); -- unconfirmed
                break;
            end
        end
    end

    -- Seal of Fury absorb as healing version, a share of the Holy damage dealt
    local fury_absorb_share = 0.01*sc.dummy_values.seal_of_fury_absorb_pct;
    for _, v in pairs(rank_seqs[spids.seal_of_fury]) do
        local spell = spells[v];
        local absorb = {};
        for k, x in pairs(spell) do
            absorb[k] = x;
        end
        absorb.alias_comp = nil;
        absorb.flags = bit.bor(spell.flags, spell_flags.absorb);
        absorb.damage_share_of = v;
        absorb.damage_share = fury_absorb_share;
        spell.healing_version = absorb;
    end

elseif sc.class == sc.classes.warrior then

    sc.shapeshift_id_to_effects = {
        [1] = {21156}, -- battle
        [2] = {7376}, -- defensive
        [3] = {7381}, -- berserker
    }

    for _, v in pairs(rank_seqs[spids.shield_slam]) do
        spells[v].direct.coef = 1;
        spells[v].direct.coef_block_value = true;
    end

    -- THREAT
    add_threat_mod_all_ranks({
        {spids.execute, 0.25},
        {spids.revenge, 1.25},
        {spids.shield_bash, 0.5},
        {spids.hamstring, 0.25},
        {spids.overpower, -0.25},
    });

    add_threat_flat_by_rank({
        { spids.shield_slam, {178, 203, 229, 254} },
        { spids.cleave, {30, 46, 62, 80, 100} },
        { spids.heroic_strike, {17, 28, 40, 60, 80, 100, 120, 145, 150} },
        { spids.slam, {30, 45, 57, 69, 81} },
    });
elseif sc.class == sc.classes.hunter then
    local flags = bit.bor(sc.aura_flags.mul, sc.aura_flags.requires_pet);
    local curve = sc.dummy_values.focused_fire_pct;
    sc.talent_effects[lookups.focused_fire] = {
        {"by_school", "dmg_mod", 0.0, {1, 2, 3, 4, 5, 6, 7}, flags, -1, 0.01, curve},
        {"raw", "phys_mod", 0.0, nil, flags, -1, 0.01, curve},
    };
    -- lone wolf
    for _, aura in ipairs(sc.talent_effects[415370]) do
        aura[sc.aura_idx_flags] = bit.bor(aura[sc.aura_idx_flags], sc.aura_flags.requires_no_pet);
    end
end

