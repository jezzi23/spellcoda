local _, sc = ...;

local L                                     = sc.L;

local spells                                = sc.spells;
local spell_flags                           = sc.spell_flags;

local clear_table                           = sc.utils.clear_table;
local table_from_schema                     = sc.utils.table_from_schema;

local update_loadout_and_effects            = sc.loadouts.update_loadout_and_effects;
local update_loadout_and_effects_diffed_from_ui = sc.loadouts.update_loadout_and_effects_diffed_from_ui;
local calculator_has_changes                = sc.loadouts.calculator_has_changes;

local cast_until_oom                        = sc.calc.cast_until_oom;
local calc_spell_eval                       = sc.calc.calc_spell_eval;
local source_alias_view                     = sc.calc.source_alias_view;
local calc_spell_threat                     = sc.calc.calc_spell_threat;

local config                                = sc.config;

---------------------------------------------------------------------------------------------------
-- General purpose spells feed implementation for external uses
local spells_feed_export = {};

local SpellsFeed = {};
SpellsFeed.__index = SpellsFeed;

local external_feeds = {};

local info, stats;

local function eval_spell(spell, eval_flags, spell_id, loadout, effects)
    if bit.band(spell.flags, spell_flags.eval) ~= 0 then
        info, stats = calc_spell_eval(spell, loadout, effects, eval_flags, spell_id);
        cast_until_oom(info, spell, stats, loadout, effects, false, eval_flags);
    else
        info, stats = calc_spell_threat(spell, loadout, effects, eval_flags);
    end
end

-- before_effects (the live character's) are given while effects are a plan with changes
local function external_feed_calc_spells(feed_data, spells_feed, spells_feed_data, loadout, effects, before_effects, plan,
                                         before_eval_flags)

    for spell_id_key, data in pairs(spells_feed_data) do

        local spell = data.spell;
        local entry = spells_feed[spell_id_key];
        if spell then
            if spell.healing_version and feed_data.prio_heal then
                spell = spell.healing_version;
            end
            spell = source_alias_view(spell, loadout);

            if bit.band(spell.flags, bit.bor(spell_flags.eval, spell_flags.only_threat)) ~= 0 then
                loadout.calculator_mode = plan;
                eval_spell(spell, feed_data.eval_flags, data.spell_id, loadout, effects);
                table_from_schema(data.info, info, feed_data.info_schema);
                table_from_schema(data.stats, stats, feed_data.stats_schema);
                entry.info = data.info;
                entry.stats = data.stats;

                if before_effects then
                    loadout.calculator_mode = false;
                    eval_spell(spell, before_eval_flags, data.spell_id, loadout, before_effects);
                    data.info_before = data.info_before or {};
                    data.stats_before = data.stats_before or {};
                    table_from_schema(data.info_before, info, feed_data.info_schema);
                    table_from_schema(data.stats_before, stats, feed_data.stats_schema);
                    entry.info_before = data.info_before;
                    entry.stats_before = data.stats_before;
                else
                    entry.info_before = data.info;
                    entry.stats_before = data.stats;
                end
            else
                entry.info = nil;
                entry.stats = nil;
                entry.info_before = nil;
                entry.stats_before = nil;
            end
        end

        entry.spell = spell;
    end
end

-- plan_effects is the calculator plan's version of effects, given while SpellCoda shows the plan
local function external_feed_calc(feed, feed_data, loadout, effects, plan_effects)
    local plan = plan_effects ~= nil and feed_data.follow_plan;
    local before_effects;
    local before_eval_flags = feed_data.eval_flags;
    if plan then
        if calculator_has_changes() then
            before_effects = effects;
            -- as the before side of our own plan comparisons
            if plan_effects.raw.wpn_skill_to_lvl ~= 0 then
                before_eval_flags = bit.bor(before_eval_flags, sc.calc.evaluation_flags.fix_weapon_skill_to_level);
            end
        end
        effects = plan_effects;
    end
    -- the loadout is shared, its flag only holds for this feed's evaluations
    local calculator_mode = loadout.calculator_mode;
    external_feed_calc_spells(feed_data, feed.spells, feed_data.spells_data, loadout, effects, before_effects, plan,
        before_eval_flags);
    external_feed_calc_spells(feed_data, feed.highest_rank_spells, feed_data.highest_rank_spells_data,
        loadout, effects, before_effects, plan, before_eval_flags);
    loadout.calculator_mode = calculator_mode;
    feed.calculator_plan = plan;
end

local function calculator_plan_shown()
    return (__sc_frame:IsShown() and __sc_frame.calculator_frame:IsShown()) or
        config.settings.general_calc_global_compare;
end

local function external_spells_update(feed, relaxed_dt)

    local feed_data = external_feeds[feed];

    if feed_data.follow_plan and calculator_plan_shown() then
        local loadout, _, _, effects, plan_effects = update_loadout_and_effects_diffed_from_ui();
        external_feed_calc(feed, feed_data, loadout, effects, plan_effects);
    else
        local loadout, _, effects = update_loadout_and_effects(relaxed_dt);
        external_feed_calc(feed, feed_data, loadout, effects);
    end

    return true;
end

local function external_feed_highest_ranks_update()
    for _, feed_data in pairs(external_feeds) do
        for spell_id, v in pairs(feed_data.highest_rank_spells_data) do
            local highest_id = sc.utils.highest_learned_rank(sc.spells[spell_id].base_id);
            v.spell_id = highest_id;
            v.spell = highest_id and spells[highest_id];
        end
    end
end

local function external_feed_reconfig(overlay_muted, overlay_disabled)
    for feed, feed_data in pairs(external_feeds) do
        if feed_data.config_fn then
            feed_data.config_fn(feed, overlay_muted, overlay_disabled);
        end
    end
end

-- the overlay updates the feeds while it runs, this tick takes over for those ignoring its mute while it does not
local feeds_tick_scheduled = false;
local feeds_update_id = 0;

local function feeds_tick()
    feeds_tick_scheduled = false;

    local active, follow_plan = false, false;
    for _, feed_data in pairs(external_feeds) do
        if not feed_data.paused and not feed_data.follow_mute then
            active = true;
            follow_plan = follow_plan or feed_data.follow_plan;
        end
    end
    if not active then
        return;
    end

    if config.settings.overlay_disable or sc.core.mute_overlay then
        local loadout, effects, plan_effects, update_id, _;
        if follow_plan and calculator_plan_shown() then
            loadout, _, _, effects, plan_effects, update_id = update_loadout_and_effects_diffed_from_ui();
        else
            loadout, _, effects, update_id = update_loadout_and_effects(0.7 / config.settings.overlay_update_freq);
        end
        if update_id > feeds_update_id then
            feeds_update_id = update_id;
            for feed, feed_data in pairs(external_feeds) do
                if not feed_data.paused and not feed_data.follow_mute then
                    external_feed_calc(feed, feed_data, loadout, effects, plan_effects);
                    if feed_data.callback_fn then
                        feed_data.callback_fn(feed);
                    end
                end
            end
        end
    end

    feeds_tick_scheduled = true;
    C_Timer.After(1.0 / config.settings.overlay_update_freq, feeds_tick);
end

local function schedule_feeds_tick()
    if not feeds_tick_scheduled then
        feeds_tick_scheduled = true;
        C_Timer.After(1.0 / config.settings.overlay_update_freq, feeds_tick);
    end
end

function SpellsFeed:Update()

    return external_spells_update(self, 0);
end

function SpellsFeed:UpdateRelaxed()

    if config.settings.overlay_disable or sc.core.mute_overlay then
        return self:Update();
    end
    return external_spells_update(self, math.huge);
end

function SpellsFeed:Pause()
    external_feeds[self].paused = true;
end

function SpellsFeed:Resume()
    external_feeds[self].paused = false;
    schedule_feeds_tick();
end

function SpellsFeed:IsPaused()
    return external_feeds[self].paused;
end

function SpellsFeed:SetEvalFlags(eval_flags)
    external_feeds[self].eval_flags = eval_flags;
end

function SpellsFeed:GetEvalFlags()
    return external_feeds[self].eval_flags;
end

function SpellsFeed:PrioritizeHeal()
    external_feeds[self].prio_heal = true;
end

function SpellsFeed:PrioritizeDamage()
    external_feeds[self].prio_heal = false;
end

function SpellsFeed:FollowCalculatorPlan()
    external_feeds[self].follow_plan = true;
end

function SpellsFeed:IgnoreCalculatorPlan()
    external_feeds[self].follow_plan = false;
end

function SpellsFeed:FollowOverlayMute()
    external_feeds[self].follow_mute = true;
end

function SpellsFeed:IgnoreOverlayMute()
    external_feeds[self].follow_mute = false;
    schedule_feeds_tick();
end

local function feed_add_spell(feed_data, spells_feed, spells_data, spell_id_key, spell_id_value)

    if spells_data[spell_id_key] or not spells[spell_id_key] then
        return;
    end

    spells_data[spell_id_key] = feed_data.spells_data_free[#feed_data.spells_data_free] or {
        info = {},
        stats = {},
    };
    feed_data.spells_data_free[#feed_data.spells_data_free] = nil;

    spells_data[spell_id_key].spell_id = spell_id_value;
    spells_data[spell_id_key].spell = spells[spell_id_value];

    spells_feed[spell_id_key] = {};
end

function SpellsFeed:AddSpell(spell_id)

    local feed_data = external_feeds[self];
    feed_add_spell(feed_data, self.spells, feed_data.spells_data, spell_id, spell_id);
end

function SpellsFeed:AddSpellHighestRankLearned(spell_id)

    local feed_data = external_feeds[self];
    feed_add_spell(
        feed_data,
        self.highest_rank_spells,
        feed_data.highest_rank_spells_data,
        spell_id,
        sc.utils.highest_learned_rank(sc.spells[spell_id].base_id)
    );
end

function SpellsFeed:RemoveSpell(spell_id)

    local feed_data = external_feeds[self];
    if feed_data.spells_data[spell_id] then

        feed_data.spells_data_free[#feed_data.spells_data_free + 1] = feed_data.spells_data[spell_id];
        feed_data.spells_data[spell_id] = nil;
    end
    self.spells[spell_id] = nil;
end

function SpellsFeed:RemoveSpellHighestRankLearned(spell_id)

    local feed_data = external_feeds[self];
    if feed_data.highest_rank_spells_data[spell_id] then

        feed_data.spells_data_free[#feed_data.spells_data_free + 1] = feed_data.highest_rank_spells_data[spell_id];
        feed_data.highest_rank_spells_data[spell_id] = nil;
    end
    self.highest_rank_spells[spell_id] = nil;
end

function SpellsFeed:RemoveAllSpells()

    local feed_data = external_feeds[self];
    for k, _ in pairs(feed_data.spells_data) do
        self:RemoveSpell(k);
    end
    for k, _ in pairs(feed_data.highest_rank_spells_data) do
        self:RemoveSpellHighestRankLearned(k);
    end
end

local function create_spells_feed(info_schema,
                                  stats_schema,
                                  on_overlay_updated_feed_fn,
                                  on_config_changed_fn)

    local new_feed = {
        spells = {},
        highest_rank_spells = {},
        calculator_plan = false,
    };
    setmetatable(new_feed, SpellsFeed);
    external_feeds[new_feed] = {
        spells_data = {},
        highest_rank_spells_data = {},
        paused = false,
        prio_heal = true,
        follow_plan = true,
        follow_mute = false,
        eval_flags = sc.overlay.overlay_eval_flags(),
        callback_fn = on_overlay_updated_feed_fn,
        config_fn = on_config_changed_fn,
        info_schema = info_schema,
        stats_schema = stats_schema,
        spells_data_free = {},
    };
    schedule_feeds_tick();

    return new_feed;
end

local function delete_spells_feed(spells_feed)

    if not spells_feed or not external_feeds[spells_feed] then
        return;
    end

    external_feeds[spells_feed] = nil;
    spells_feed.spells = nil;
end
---------------------------------------------------------------------------------------------------
spells_feed_export.create                             = create_spells_feed;
spells_feed_export.delete                             = delete_spells_feed;
spells_feed_export.external_feed_highest_ranks_update = external_feed_highest_ranks_update;
spells_feed_export.external_feed_reconfig             = external_feed_reconfig;
spells_feed_export.external_feed_calc                 = external_feed_calc;
spells_feed_export.external_feeds                     = external_feeds;

sc.spells_feed = spells_feed_export;
