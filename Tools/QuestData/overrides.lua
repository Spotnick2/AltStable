-- Tools/QuestData/overrides.lua - hand-kept fixes on top of QuestieDB (#374)
--
-- SPDX-License-Identifier: GPL-3.0-or-later
-- Every line says why. The in-game per-zone check feeds this file: a zone that cannot reach
-- 100% for a character, or a quest that is not there, is fixed here, then the generator runs.

return {
    -- Level caps QuestieDB lacks (requiredMaxLevel). Past the cap, an undone quest is "missed".
    maxLevel = {
        [98895] = 39, -- Darkspear Islands Clash, the 30-39 bracket (Codex review, plan r5)
        [98897] = 49, -- Darkspear Islands Clash, the 40-49 bracket
    },

    -- Link fields QuestieDB gets wrong, by quest: any of breadcrumbForQuestId,
    -- nextQuestInChain, parentQuest. They apply to both factions' reads.
    links = {
        -- Cenarion Aid (priest): QuestieDB 1.1.11 points its breadcrumb and next quest at
        -- itself. It is the breadcrumb to Of Coursers We Know (8255), which no longer needs
        -- it, and can't be taken once 8255 is done (questing.wiki, Codex review of #655).
        [8254] = { breadcrumbForQuestId = 8255, nextQuestInChain = 8255 },
    },

    -- Whole fields QuestieDB gets wrong, by quest and by its field names, put in place of its
    -- own on every read, before any rule looks at them. The report names one QuestieDB has
    -- since put right: remove it then.
    fields = {
        -- The Horde warlock's level 20 choice, Devourer of Souls: 1472 or 1507, never both.
        -- QuestieDB 1.1.11 had every later step of each route exclude the other route's start;
        -- 1.1.15 keeps that on the two starts only, which leaves the route not taken looking
        -- open from its second step on (Codex review of #738).
        [1474] = { exclusiveTo = { 1507 } },
        [1476] = { exclusiveTo = { 1507 } },
        [65593] = { exclusiveTo = { 1507 } },
        [65597] = { exclusiveTo = { 1507 } },
        [1508] = { exclusiveTo = { 1472 } },
        [1509] = { exclusiveTo = { 1472 } },
        [1510] = { exclusiveTo = { 1472 } },
        [1511] = { exclusiveTo = { 1472 } },
        [1512] = { exclusiveTo = { 1472 } },
        [1513] = { exclusiveTo = { 1472 } },
        [1515] = { exclusiveTo = { 1472 } },
        [65601] = { exclusiveTo = { 1472 } },
        [65604] = { exclusiveTo = { 1472 } },
        [65610] = { exclusiveTo = { 1472 } },
        -- Legacy Reward: Spectral Bear Cub, 25 account-wide Legacy Points, from the neutral
        -- innkeeper in Ratchet. QuestieDB 1.1.16 limits it to warriors, paladins and hunters
        -- (1.1.15 to Horde warriors and paladins); 1.1.11 didn't, Polestar's record has no
        -- limit, and QuestieDB itself has none on the same track's air rifle (96339). Not
        -- checked in game (Codex review of #738).
        [96383] = { requiredClasses = 0 },
        -- Loren Ravenlock's raid armor turn-ins in Mount Hyjal: six quests, each in three
        -- copies by class. QuestieDB 1.1.16 limits all 18 to the Horde, but they are the only
        -- set there is, and Wowhead (99010, 98974) and questing.wiki (98974) list them for
        -- both factions. Not checked in game (Codex review of #752).
        [98969] = { requiredRaces = 0 }, [98970] = { requiredRaces = 0 }, [98974] = { requiredRaces = 0 },
        [98979] = { requiredRaces = 0 }, [98981] = { requiredRaces = 0 }, [99004] = { requiredRaces = 0 },
        [99008] = { requiredRaces = 0 }, [99010] = { requiredRaces = 0 }, [99015] = { requiredRaces = 0 },
        [99019] = { requiredRaces = 0 }, [99020] = { requiredRaces = 0 }, [99025] = { requiredRaces = 0 },
        [99027] = { requiredRaces = 0 }, [99030] = { requiredRaces = 0 }, [99033] = { requiredRaces = 0 },
        [99036] = { requiredRaces = 0 }, [99039] = { requiredRaces = 0 }, [99042] = { requiredRaces = 0 },
        -- Secret of the Barrow Deeps: the Corrupted Gemstone (item 277154) starts 96265, and
        -- turning it in opens 96266. QuestieDB 1.1.16 lacks both links, and limits each step to
        -- some classes, not the same ones; the gemstone has no class limit (Wowhead) and
        -- Method's walkthrough names none. Not checked in game (Codex review of #752).
        [96265] = { startedBy = { [3] = { 277154 } }, requiredClasses = 0 },
        [96266] = { preQuestSingle = { 96265 }, requiredClasses = 0 },
    },

    -- Quests left out entirely (not in the game on Forever, though QuestieDB lists them).
    exclude = {
    },

    -- Instance area IDs that are raids. QuestieDB's dungeon table mixes dungeons, raids and
    -- battlegrounds; everything in it not listed here or in battlegrounds is a dungeon.
    raids = {
        [1977] = true, -- Zul'Gurub
        [2159] = true, -- Onyxia's Lair
        [2677] = true, -- Blackwing Lair
        [2717] = true, -- Molten Core
        [3428] = true, -- Temple of Ahn'Qiraj
        [3429] = true, -- Ruins of Ahn'Qiraj
        [3456] = true, -- Naxxramas
        [3606] = true, -- Hyjal Summit (the TBC raid's area)
        [16597] = true, -- Hyjal Summit, Forever's own (#751)
        [16871] = true, -- The Barrow Deeps (#751)
    },

    -- Battleground area IDs (their quests go to the Battlegrounds group with sort -25).
    battlegrounds = {
        [2597] = true, -- Alterac Valley
        [3277] = true, -- Warsong Gulch
        [3358] = true, -- Arathi Basin
        [16606] = true, -- Darkspear Islands: a PvP instance like the two above (AreaTable map 2997,
                         -- instance type PvP in the 70888 Map table; Codex on #394)
    },

    -- Instances QuestieDB lists as dungeons that are places in a zone, and their continent.
    asZone = {
        [2257] = "EK", -- Deeprun Tram (its own continent 369 in the client), shown in Eastern Kingdoms
    },

    -- Areas whose quests are profession quests (their own row in Professions).
    professionAreas = {
        [16941] = true, -- Craftsman's Writs: QuestieDB has no skill or repeatable flag for them
    },

    -- Areas whose quests count only once done ("unsure"): QuestieDB can't say who can take
    -- them, or whether they can be done again. Zoneless quests (0) are always unsure.
    unsureAreas = {
        [16941] = true, -- Craftsman's Writs
    },

    -- Quests that count only once done ("unsure"), by quest: nothing shows they can be taken yet.
    unsure = {
        -- Armaments of War, one per class (mage and warlock share one), after The Calling
        -- (8315). Questie 12.22 no longer holds them for a later phase, but QuestieDB 1.1.16's
        -- recorded quest XP has The Calling and none of these eight (#751). When it has them,
        -- the lines can go.
        [8316] = true, [8376] = true, [8377] = true, [8378] = true,
        [8379] = true, [8380] = true, [8381] = true, [8382] = true,
    },

    -- Profile differences checked and accepted, so the report shows only new ones: one field by
    -- name, or several as a set. Most of these quests have a class-dependent follow-up
    -- (nextQuestInChain): harmless, since a follow-up can only be done after the quest, so the
    -- closure rule never fires wrongly.
    knownDifferences = {
        -- Ground to Keep (Arathi Highlands): QuestieDB 1.1.11's Forever fixes make it a Horde
        -- rogue quest under The Syndicate Sting (96786), in the Horde read only. Wowhead Forever
        -- has it as Groundskeeper Lomar's Stromgarde Keep quest (#652, 2026-12-08), so the base
        -- read ships, as it did before.
        [92867] = { requiredRaces = true, requiredClasses = true, parentQuest = true },
        [8315] = "nextQuestInChain", -- The Calling (AQ)
        [8977] = "nextQuestInChain", -- dungeon set quests (Dungeon Set 1 / 2 chains)
        [8978] = "nextQuestInChain",
        [8997] = "nextQuestInChain",
        [8998] = "nextQuestInChain",
        [9015] = "nextQuestInChain",
    },

    -- Zone names the client's AreaTable lacks or spells differently (area ID -> English name).
    names = {
        [16941] = "Craftsman's Writs", -- the client's area is "Crafting" (CraftingQuestNameOnly)
    },
}
