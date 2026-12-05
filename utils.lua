local utils = {};

local _, sc = ...;

local spells                        = sc.spells;
local spell_flags                   = sc.spell_flags;
local rank_seqs                     = sc.rank_seqs;
---------------------------------------------------------------------------------------------------

local function client_matches(mask)
    return bit.band(sc.client_flag, mask) ~= 0;
end

-- Forever returns secret numbers for e.g. UnitHealth/UnitPower, which addons cannot do arithmetic on
local is_secret = issecretvalue or function() return false; end;

local function any_secret(...)
    for i = 1, select("#", ...) do
        if is_secret((select(i, ...))) then
            return true;
        end
    end
    return false;
end

local function secret_or(v, fallback)
    if is_secret(v) then
        return fallback;
    end
    return v;
end

local function spell_book_shown()
    if SpellBookFrame then
        return SpellBookFrame:IsShown();
    end
    return PlayerSpellsFrame and PlayerSpellsFrame.SpellBookFrame:IsVisible();
end

local function deep_table_copy(obj, seen)
  if type(obj) ~= 'table' then
      return obj;
  end
  if seen and seen[obj] then
      return seen[obj];
  end
  local s = seen or {};
  local res = setmetatable({}, getmetatable(obj));
  s[obj] = res;
  for k, v in pairs(obj) do
      res[deep_table_copy(k, s)] = deep_table_copy(v, s);
  end
  return res;
end

local function clear_table(t)
    -- in cases when table address must not change
    for k in pairs(t) do
        t[k] = nil;
    end
end

local function spell_cost(spell_id)

    local costs = C_Spell.GetSpellPowerCost(spell_id);
    if costs then
        local cost_table = costs[1];
        if cost_table then
            if cost_table.cost then
                return cost_table.cost, cost_table.name;
            else
                return nil;
            end
        end
    end
end

local function spell_cast_time(spell_id)

    local cast_time = C_Spell.GetSpellInfo(spell_id).castTime;
    if cast_time  then
        cast_time = cast_time/1000;
    end
    if spells[spell_id] and spells[spell_id].gcd > 0 then
        cast_time = cast_time or 0.0;
        cast_time = math.max(spells[spell_id].gcd, cast_time);
    end

    return cast_time;
end

local function best_rank_by_lvl(spell, lvl)
    local n = #sc.rank_seqs[spell.base_id];
    local i = n;
    while i ~= 0 do
        if spells[sc.rank_seqs[spell.base_id][i]].lvl_req <= lvl then
            return spells[sc.rank_seqs[spell.base_id][i]];
        end
        i = i - 1;
    end
    return nil;
end

local get_faction_data = C_Reputation and C_Reputation.GetFactionDataByID;
local function faction_standing(id)
    if get_faction_data then
        local data = get_faction_data(id);
        if not data then
            return nil;
        end
        return data.name, data.reaction;
    end
    local name, _, standing = GetFactionInfoByID(id);
    return name, standing;
end

local function highest_learned_rank(base_id)
    local n = #sc.rank_seqs[base_id];
    local i = n;
    while i ~= 0 do
        if IsSpellKnownOrOverridesKnown(sc.rank_seqs[base_id][i]) or
            IsSpellKnownOrOverridesKnown(sc.rank_seqs[base_id][i], true) then
            return sc.rank_seqs[base_id][i];
        end
        i = i - 1;
    end
    return nil;
end

local function next_rank(spell_data)
    return spells[sc.rank_seqs[spell_data.base_id][spell_data.rank + 1]];
end

local effect_colors = {
    --normal                  = { 232 / 255, 225 / 255,  32 / 255 },
    --crit                    = { 252 / 255,  69 / 255,   3 / 255 },
    --old_rank                = { 252 / 255,  69 / 255,   3 / 255 },
    --target_info             = {  70 / 255, 130 / 255, 180 / 255 },
    --avoidance_info          = {  70 / 255, 130 / 255, 180 / 255 },
    --expectation             = { 255 / 255, 128 / 255,   0 / 255 },
    --effect_per_sec          = { 255 / 255, 128 / 255,   0 / 255 },
    --execution_time          = { 149 / 255,  53 / 255,  83 / 255 },
    --cost                    = {   0 / 255, 255 / 255, 255 / 255 },
    --effect_per_cost         = {   0 / 255, 255 / 255, 255 / 255 },
    --cost_per_sec            = {   0 / 255, 255 / 255, 255 / 255 },
    --effect_until_oom        = { 255 / 255, 128 / 255,   0 / 255 },
    --casts_until_oom         = {   0 / 255, 255 / 255,   0 / 255 },
    --time_until_oom          = {   0 / 255, 255 / 255,   0 / 255 },
    --sp_effect               = { 138 / 255, 134 / 255, 125 / 255 },
    --stat_weights            = {   0 / 255, 255 / 255,   0 / 255 },
    --spell_rank              = { 138 / 255, 134 / 255, 125 / 255 },
    --threat                  = { 150 / 255, 105 / 255,  25 / 255 },
};

local function assign_color_tag(color_tag, index, val)
    if not effect_colors[color_tag] then
        effect_colors[color_tag] = {0, 0, 0};
    end
    effect_colors[color_tag][index] = val/255;
end

local function effect_color(effect)
    if not effect_colors[effect] then
        return 0, 0, 0;
    end
    return effect_colors[effect][1], effect_colors[effect][2], effect_colors[effect][3];
end

local function color_by_lvl_diff(clvl, other_lvl)
    if other_lvl + 6 <= clvl then
        return "|cFFA9A9A9";
    elseif other_lvl + 3 <= clvl then
        return "|cFF00FF00";
    elseif other_lvl - 2 <= clvl then
        return "|cFFFFFF00";
    elseif other_lvl - 3 <= clvl then
        return "|cFFFF4500";
    else
        return "|cFFFF0000";
    end
end

local function format_number(val, max_accuracy_digits, round_down)

    if not val then
        return "";
    end
    local abs_val = math.abs(val);
    if val ~= val then
        return "∞";
    elseif (abs_val < 100.0 and max_accuracy_digits >= 2) then
        return string.format("%.2f", val);
    elseif (abs_val < 1000.0 and max_accuracy_digits >= 1) then
        return string.format("%.1f", val);
    elseif (abs_val < 10000.0) then
        if round_down then
            return string.format("%.0f", math.floor(val));
        else
            return string.format("%.0f", val);
        end
    elseif (abs_val < 1000000.0) then
        return string.format("%.1fk", val/1000);
    elseif (abs_val < 10000000000.0) then
        return string.format("%.1fm", val/1000000);
    else
        return "∞";
    end
end

local function format_dur(secs)
    if not secs or secs < 0 then
        return "";
    elseif secs > 10000000 then
        return "∞";
    end
    secs = math.floor(secs);
    if secs > 60 then
        return string.format("%dm%ds", math.floor(secs/60), secs%60);
    else
        return string.format("%ds", secs);
    end
end

local function format_number_signed_colored(val, max_accuracy_digits)

    local normal_format = format_number(val, max_accuracy_digits);

    if normal_format == "∞" then
        return normal_format;
    elseif val < 0 then
        return "|cFFFF0000"..normal_format.."|r";
    elseif val > 0 then
        return "|cFF00FF00"..normal_format.."|r";
    else
        return normal_format;
    end
end

-- Helper functions
-- mana per second from spirit while not casting
local function spirit_mana_regen(lvl, spirit, intellect)
    local by_lvl = sc.mana_regen_per_spirit_by_lvl;
    if not by_lvl then
        return 0;
    end
    local scaling = sc.scaling;
    local regen = (by_lvl[lvl] or 0) * spirit;
    if scaling.mana_regen_sqrt_int then
        regen = regen * math.sqrt(intellect);
    end
    regen = scaling.mana_regen_base + regen;
    if scaling.mana_regen_cap_per_spirit then
        regen = math.min(regen, scaling.mana_regen_cap_per_spirit * spirit);
    end
    return 0.001 + regen;
end
local function spell_coef_lvl_adjusted(coef, lvl_req)
    local coef_mod = 1.0;
    if (lvl_req ~= 0) then
        coef_mod = math.min(1, 1 - (20 - lvl_req) * 0.0375);
    end
    return coef * coef_mod;
end
local function add_threat_flat_by_rank(list)
    for _, v in ipairs(list) do
        local spell_base_id = v[1];
        local threat_by_rank = v[2];
        for rank, threat in ipairs(threat_by_rank) do
            local spell = spells[rank_seqs[spell_base_id][rank]];
            local anycomp = spell.direct or spell.periodic;
            if bit.band(spell.flags, spell_flags.eval) ~= 0 then
                anycomp.threat_mod_flat = (anycomp.threat_mod_flat or 0.0) + threat;
            else
                -- spell is without any components
                spell.periodic = nil;
                if not spell.direct then
                    spell.direct = {};
                    spell.direct.flags = 0;
                end
                spell.direct.threat_mod_flat = (spell.direct.threat_mod_flat or 0.0) + threat;
                -- spells with no eval will have anyschool defined
                spell.direct.school1 = spell.anyschool;
                spell.flags = bit.bor(spell.flags, spell_flags.only_threat);
            end
        end
    end
end
local function add_threat_mod_all_ranks(list)
    for _, v in ipairs(list) do
        local spell_base_id = v[1];
        local threat_mod = v[2];
        for _, spid in ipairs(rank_seqs[spell_base_id]) do
            local spell = spells[spid];
            if spell.direct then
                spell.direct.threat_mod = threat_mod;
            end
            if spell.periodic then
                spell.periodic.threat_mod = threat_mod;
            end
        end
    end
end
local function alias_all_ranks(base_id, alias_id)
    for _, spid in ipairs(rank_seqs[base_id]) do
        local spell = spells[spid];
        spell.alias = alias_id;
        spell.flags = bit.bor(spell.flags, spell_flags.alias);
    end
end


local lname_cache = {};
local function spell_lname(spell_id)
    local lname = lname_cache[spell_id];
    if not lname then
        local name = C_Spell.GetSpellName(spell_id);
        lname_cache[spell_id] = name;
        return name;
    else
        return lname;
    end
end

local function curve_value(pts, curve_id)
    if pts == 0 then
        return 0;
    end
    local curve = sc.curves[curve_id];
    local val = curve and curve[pts];
    if not val then
        if __spellcoda_debug__ then
            print("SpellCoda: Missing curve point, curve id:", curve_id, " pts:", pts);
        end
        return 0;
    end
    return val;
end

-- effects.raw.class_misc is four 8 bit counters
local function class_misc_one(counter)
    return 2 ^ (8 * counter);
end

local function class_misc_count(effects, counter)
    return bit.band(bit.rshift(effects.raw.class_misc, 8 * counter), 255);
end

local dummy_min_idx = 1;
local dummy_max_idx = 2;
local dummy_iid_idx = 3;
local dummy_curve_idx = 4;
local function dummy_value(dummy_id, iid, pts)
    local dummy = sc.dummies[dummy_id];
    if dummy then
        for _, v in pairs(dummy) do
            if v[dummy_iid_idx] == iid then
                local curve_id = v[dummy_curve_idx];
                if not curve_id then
                    return v[dummy_min_idx];
                end
                if not pts then
                    if __spellcoda_debug__ then
                        print("Dummy has curve id but no pts given, spell id:", dummy_id, " iid:", iid, " curve id:", curve_id);
                    end
                    return 0;
                end
                return curve_value(pts, curve_id);
            end
        end
    end
    if __spellcoda_debug__ then
        print("Missing dummy value for spell id:", dummy_id, " iid:", iid);

    end
    return 0;
end

local function talent_dummy_value(name, iid, pts)
    if pts == 0 then
        return 0;
    end
    if sc.talent_ranks then
        return dummy_value(sc.talent_ranks[sc.talent_idx[name]][pts], iid);
    end
    return dummy_value(sc.lookups[name], iid, pts);
end

local function write_item_info_from_link(info, link)

    local link_fields = link and link:match("item:(.+)");
    if not link or not link_fields then
        -- reused buffers must not keep the previous item
        info.link = nil;
        info.id = nil;
        info.gem1 = nil;
        info.gem2 = nil;
        info.gem3 = nil;
        info.gem4 = nil;
        info.enchant_id = nil;
        info.suffix_id = nil;
        info.inv_type = nil;
        info.class_id = nil;
        info.subclass_id = nil;
        info.quality = nil;
        info.ilvl = nil;

        return false;
    end

    local item_id, enchant_id, gem1, gem2, gem3, gem4, suffix_id =
        strsplit(":", link_fields); -- works for link from SetHyperLink link too

    -- this format is expected by item comparison method
    info.link = link;
    info.id = tonumber(item_id);
    info.suffix_id = tonumber(suffix_id);
    info.enchant_id = tonumber(enchant_id);
    info.gem1 = tonumber(gem1);
    info.gem2 = tonumber(gem2);
    info.gem3 = tonumber(gem3);
    info.gem4 = tonumber(gem4);

    _, _, _, info.inv_type, _, info.class_id, info.subclass_id = C_Item.GetItemInfoInstant(link);
    _, _, info.quality, info.ilvl = C_Item.GetItemInfo(link); -- might not work when data is cold

    return true;
end

local item_data_callbacks = {};

-- true when the item data is cached, otherwise requests it and calls callback(item_id, success) once it arrives
local function request_item_data(item_id, callback)
    if C_Item.IsItemDataCachedByID(item_id) then
        return true;
    end
    local callbacks = item_data_callbacks[item_id];
    if not callbacks then
        callbacks = {};
        item_data_callbacks[item_id] = callbacks;
    end
    callbacks[callback] = true;
    C_Item.RequestLoadItemDataByID(item_id);
    return false;
end

local function item_data_received(item_id, success)
    local callbacks = item_data_callbacks[item_id];
    if not callbacks then
        return;
    end
    item_data_callbacks[item_id] = nil;
    for callback in pairs(callbacks) do
        callback(item_id, success);
    end
end

-- combat rating defs not in vanilla client but needed for generality
local combat_ratings = {
    CR_DEFENSE_SKILL                  = CR_DEFENSE_SKILL                    or 2,
    CR_DODGE                          = CR_DODGE                            or 3,
    CR_PARRY                          = CR_PARRY                            or 4,
    CR_BLOCK                          = CR_BLOCK                            or 5,
    CR_HIT_MELEE                      = CR_HIT_MELEE                        or 6,
    CR_HIT_RANGED                     = CR_HIT_RANGED                       or 7,
    CR_HIT_SPELL                      = CR_HIT_SPELL                        or 8,
    CR_CRIT_MELEE                     = CR_CRIT_MELEE                       or 9,
    CR_CRIT_RANGED                    = CR_CRIT_RANGED                      or 10,
    CR_CRIT_SPELL                     = CR_CRIT_SPELL                       or 11,
    CR_RESILIENCE_CRIT_TAKEN          = CR_RESILIENCE_CRIT_TAKEN            or 15,
    CR_RESILIENCE_PLAYER_DAMAGE_TAKEN = CR_RESILIENCE_PLAYER_DAMAGE_TAKEN   or 16,
    CR_HASTE_MELEE                    = CR_HASTE_MELEE                      or 18,
    CR_HASTE_RANGED                   = CR_HASTE_RANGED                     or 19,
    CR_HASTE_SPELL                    = CR_HASTE_SPELL                      or 20,
    CR_EXPERTISE                      = CR_EXPERTISE                        or 24,
};

local function table_from_schema(dst, src, schema)
    clear_table(dst);
    if schema then
        for _, k in ipairs(schema) do
            dst[k] = src[k];
        end
    else
        for k, v in pairs(src) do
            dst[k] = v;
        end
    end
end

-- -1, 0 or 1 as client build string a ("1.60.1.71139") is older than, equal to or newer than b, number by number
-- from the left, a missing number counts as 0
local function compare_builds(a, b)
    local next_a = string.gmatch(a, "[^.]+");
    local next_b = string.gmatch(b, "[^.]+");
    for _ = 1, 4 do
        local x = tonumber(next_a() or 0) or 0;
        local y = tonumber(next_b() or 0) or 0;
        if x ~= y then
            return x < y and -1 or 1;
        end
    end
    return 0;
end

-- days between the running client's build date (GetBuildInfo) and today, 0 when a date can not be read
local client_age_days = 0;
do
    local months = { Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6,
        Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12
    };
    local client_month_str, client_day, client_year = sc.client_date_loaded:match("(%a+)%s+(%d+)%s+(%d+)");
    local month_str, day, year = date("%b %d %Y"):match("(%a+)%s+(%d+)%s+(%d+)");
    if client_month_str and client_day and client_year and month_str and day and year then
        local client_build_time = time({year = tonumber(client_year), month = months[client_month_str] or 1, day = tonumber(client_day)});
        local now = time({year = tonumber(year), month = months[month_str] or 1, day = tonumber(day)});
        client_age_days = math.abs(now - client_build_time) / 86400;
    end
end

--------------------------------------------------------------------------------
utils.client_matches                = client_matches;
utils.compare_builds                = compare_builds;
utils.client_age_days               = client_age_days;
utils.faction_standing              = faction_standing;
utils.spell_book_shown              = spell_book_shown;
utils.is_secret                     = is_secret;
utils.any_secret                    = any_secret;
utils.secret_or                     = secret_or;
utils.deep_table_copy               = deep_table_copy;
utils.clear_table                   = clear_table;
utils.spell_cost                    = spell_cost;
utils.spell_cast_time               = spell_cast_time;
utils.format_number                 = format_number;
utils.color_by_lvl_diff             = color_by_lvl_diff;
utils.format_number_signed_colored  = format_number_signed_colored;
utils.format_dur                    = format_dur;
utils.best_rank_by_lvl              = best_rank_by_lvl;
utils.highest_learned_rank          = highest_learned_rank
utils.next_rank                     = next_rank;
utils.effect_color                  = effect_color;
utils.effect_colors                 = effect_colors;
utils.spell_coef_lvl_adjusted       = spell_coef_lvl_adjusted;
utils.add_threat_flat_by_rank       = add_threat_flat_by_rank;
utils.add_threat_mod_all_ranks      = add_threat_mod_all_ranks;
utils.alias_all_ranks               = alias_all_ranks;
utils.spell_lname                   = spell_lname;
utils.curve_value                   = curve_value;
utils.dummy_value                   = dummy_value;
utils.talent_dummy_value            = talent_dummy_value;
utils.class_misc_one                = class_misc_one;
utils.class_misc_count              = class_misc_count;
utils.assign_color_tag              = assign_color_tag;
utils.write_item_info_from_link     = write_item_info_from_link;
utils.request_item_data             = request_item_data;
utils.item_data_received            = item_data_received;
utils.table_from_schema             = table_from_schema;
utils.combat_ratings                = combat_ratings;
utils.spirit_mana_regen             = spirit_mana_regen;

sc.utils = utils;
sc.ext = {};

