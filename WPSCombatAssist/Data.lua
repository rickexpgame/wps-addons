-- WPS Combat Assist：各职业、各专精用到的技能编号（客户端 12.1.5.70961）。
-- 编号都在 wago.tools 的 SpellName 表（同一版本）里核对过；名字是繁体客户端原名。
--
-- 每个职业：
--   specs[专精编号] = {
--     name      = 状态里显示的专精短名,
--     burst     = { { id =, label = 提示字里的短名, pre = 先放的不占公共冷却的技能 }, ... }  按顺序取第一个学会的
--     defensive = { { id =, label = }, ... }   自身血量低时提示的保命技能，按顺序取第一个学会的
--     side      = { kind = "eclipse", base =, alt = }   平衡德：右侧按钮换成蝕星蔽月
--     dots      = { { cast = 施放编号, aura = 目标身上的减益编号, hasCooldown =, requires = 天赋, unless = 天赋 }, ... }
--                 治疗专精不列持续伤害（治疗时只看队伍）
--     focus     = { { ids = {...}, label =, dispel = true/nil }, ... }   治疗专精的专注目标按钮
--   }
--   focus = { ... }   整个职业都用的专注按钮（德鲁伊：野性也要癒合）
--   purge = { { id =, types = { Enrage = true, Magic = true }, specs = {[专精]=true}/nil, requires = 天赋 }, ... }
--           驱散敌人增益；只收能指定一只怪施放的技能（扇形、地面目标、宠物技能不收）
local _, ns = ...
ns.DATA = {
    DRUID = {
        -- 11-25 用户（野性）：队友点击要能放癒合；守护没点塞纳留斯之梦时熊形态下不放（读条会掉熊）
        focus = {
            { ids = { 8936 }, label = "癒合", bearBlock = { spec = 104, unless = 372119 } },
            { ids = { 774 }, label = "回春" },
            { ids = { 88423, 2782 }, label = "解毒", dispel = true },   -- 自然療癒（恢復）／解除腐化
        },
        purge = { { id = 2908, types = { Enrage = true } } },          -- 安撫
        specs = {
            [102] = {
                name = "平衡",
                -- 11-26 用户：平衡下中间两个按钮改成化身和月蝕
                burst = { { id = 102560, label = "化身" }, { id = 194223, label = "星穹連線" } },
                -- 蝕星蔽月本体是日蝕，读过星火術后游戏用光环 1233353 换成月蝕（wago SpellEffect：光环 332）
                side = { kind = "eclipse", base = 1233346, alt = 1233272 },
                defensive = { { id = 22812, label = "樹皮術" } },
                dots = { { cast = 8921, aura = 164812 }, { cast = 93402, aura = 164815 } },   -- 月火術、日炎術
            },
            [103] = {
                name = "野性",
                burst = { { id = 102543, label = "化身", pre = 5217 }, { id = 106951, label = "狂暴", pre = 5217 } },
                defensive = { { id = 61336, label = "求生本能" } },
                -- 11-25 战斗日志：掃擊 1822 → 155722；撕扯 1079；狂上加狂 1243807 → 1244079（有冷却）
                dots = {
                    { cast = 1822, aura = 155722 },
                    { cast = 1079, aura = 1079 },
                    { cast = 1243807, aura = 1244079, hasCooldown = true },
                },
            },
            [104] = {
                name = "守护",
                burst = { { id = 102558, label = "化身" }, { id = 50334, label = "狂暴" } },
                defensive = { { id = 61336, label = "求生本能" } },
            },
            [105] = {
                name = "恢復",
                -- 不显示持续伤害（11-28 前恢復就不显示，治疗时只看队伍）
                burst = { { id = 391528, label = "召集魂靈" }, { id = 33891, label = "生命之樹" }, { id = 740, label = "寧靜" } },
                defensive = { { id = 22812, label = "樹皮術" }, { id = 102342, label = "鐵樹皮術" } },
            },
        },
    },

    -- 以下各职业：编号按 wago.tools SpellName（12.1.5.70961）核对；选哪些技能参考 Method.gg 12.1.5 职业攻略
    -- （Icy Veins 网页拒绝访问，部分只看到搜索摘要）。没有在游戏里实测。

    WARRIOR = {
        purge = {},
        specs = {
            [71] = {
                name = "武器",
                burst = { { id = 107574, label = "巨像化身" }, { id = 167105, label = "千鈞潰擊" }, { id = 262161, label = "破戰制霸" } },
                defensive = { { id = 118038, label = "劍下亡魂" }, { id = 97462, label = "振奮咆哮" } },
                dots = { { cast = 772, aura = 388539 } },   -- 撕裂（天赋）；施放本身没有触发效果，按名字和机制对应
            },
            [72] = {
                name = "狂怒",
                burst = { { id = 1719, label = "魯莽" }, { id = 107574, label = "巨像化身" } },
                defensive = { { id = 184364, label = "狂怒恢復" }, { id = 97462, label = "振奮咆哮" } },
            },
            [73] = {
                name = "防護",
                burst = { { id = 107574, label = "巨像化身" }, { id = 385952, label = "盾牌衝鋒" } },
                defensive = { { id = 871, label = "盾牆" }, { id = 12975, label = "破釜沉舟" }, { id = 97462, label = "振奮咆哮" } },
            },
        },
    },

    PALADIN = {
        purge = {},
        specs = {
            [65] = {
                name = "神聖",
                burst = { { id = 31884, label = "復仇之怒" }, { id = 216331, label = "復仇十字軍" } },
                defensive = { { id = 642, label = "聖盾術" }, { id = 498, label = "聖佑術" } },
                focus = {
                    { ids = { 19750 }, label = "閃現" },          -- 聖光閃現
                    { ids = { 20473 }, label = "震擊" },          -- 神聖震擊
                    { ids = { 4987 }, label = "淨化", dispel = true },   -- 淨化術
                },
            },
            [66] = {
                name = "防護",
                burst = { { id = 31884, label = "復仇之怒" }, { id = 389539, label = "哨兵" } },
                defensive = { { id = 31850, label = "忠誠防衛者" }, { id = 86659, label = "遠古諸王" }, { id = 642, label = "聖盾術" } },
            },
            [70] = {
                name = "懲戒",
                -- 231895 是十字軍天赋（现在也叫復仇之怒）；點了光輝榮耀時不施放復仇之怒，退到灰燼甦醒
                burst = { { id = 231895, label = "復仇之怒" }, { id = 31884, label = "復仇之怒" }, { id = 255937, label = "灰燼甦醒" } },
                defensive = { { id = 642, label = "聖盾術" }, { id = 403876, label = "聖佑術" } },
            },
        },
    },

    DEATHKNIGHT = {
        purge = {},
        specs = {
            [250] = {
                name = "血魄",
                burst = { { id = 49028, label = "符文武器幻舞" } },
                defensive = { { id = 55233, label = "血族之裔" }, { id = 48792, label = "冰錮堅韌" } },
                dots = { { cast = 50842, aura = 55078 } },   -- 血魄沸騰 → 血魄瘟疫
            },
            [251] = {
                name = "冰霜",
                -- 冰霜熱病不列：攻略说法不一（有的说只在白霜触发时放凜風衝擊），提示「缺」会误导
                burst = { { id = 51271, label = "冰霜之柱" }, { id = 47568, label = "強力符文武器" } },
                defensive = { { id = 48792, label = "冰錮堅韌" }, { id = 48707, label = "反魔法護罩" } },
            },
            [252] = {
                name = "穢邪",
                burst = { { id = 42650, label = "亡靈大軍" }, { id = 1233448, label = "黑暗變身" } },
                defensive = { { id = 48792, label = "冰錮堅韌" }, { id = 48707, label = "反魔法護罩" } },
                dots = { { cast = 77575, aura = 191587 } },  -- 爆發 → 致命瘟疫
            },
        },
    },

    DEMONHUNTER = {
        purge = { { id = 278326, types = { Magic = true } } },   -- 吞噬魔法（天赋）
        specs = {
            [577] = {
                name = "災虐",
                burst = { { id = 191427, label = "惡魔化身" }, { id = 370965, label = "獵殺追擊" } },
                defensive = { { id = 198589, label = "殘影" }, { id = 196718, label = "黑暗" } },
            },
            [581] = {
                name = "復仇",
                burst = { { id = 187827, label = "惡魔化身" }, { id = 212084, label = "魔化破滅" } },
                defensive = { { id = 204021, label = "熾炎烙印" }, { id = 203720, label = "惡魔尖刺" } },
            },
            [1480] = {
                name = "噬滅",   -- 至暗之夜新专精（远程智力）
                burst = { { id = 1217605, label = "虛無化身" }, { id = 1246167, label = "獵殺追擊" } },
                defensive = { { id = 198589, label = "殘影" }, { id = 196718, label = "黑暗" } },
            },
        },
    },

    HUNTER = {
        purge = { { id = 19801, types = { Enrage = true, Magic = true } } },   -- 寧神射擊（天赋）
        specs = {
            [253] = {
                name = "野獸控制",
                -- 倒刺射擊不列：攻略不当作要维持的持续伤害
                burst = { { id = 19574, label = "狂野怒火" } },
                defensive = { { id = 264735, label = "適者生存" }, { id = 186265, label = "巨龜守護" }, { id = 109304, label = "心曠神怡" } },
            },
            [254] = {
                name = "射擊",
                burst = { { id = 288613, label = "強擊" } },
                defensive = { { id = 264735, label = "適者生存" }, { id = 186265, label = "巨龜守護" }, { id = 109304, label = "心曠神怡" } },
            },
            [255] = {
                name = "生存",
                -- 至暗之夜：擊倒取代了協同攻擊
                burst = { { id = 1250646, label = "擊倒" }, { id = 1261193, label = "火槍" } },
                defensive = { { id = 264735, label = "適者生存" }, { id = 186265, label = "巨龜守護" }, { id = 109304, label = "心曠神怡" } },
            },
        },
    },

    ROGUE = {
        purge = { { id = 5938, types = { Enrage = true } } },   -- 毒襲：移除狂暴（近战距离）
        specs = {
            [259] = {
                name = "刺殺",
                burst = { { id = 360194, label = "死亡印記" }, { id = 385627, label = "王禍" } },
                defensive = { { id = 31224, label = "暗影披風" }, { id = 5277, label = "閃避" }, { id = 185311, label = "赤紅藥瓶" } },
                dots = { { cast = 703, aura = 703 }, { cast = 1943, aura = 1943 } },   -- 絞喉、割裂
            },
            [260] = {
                name = "暴徒",
                burst = { { id = 13750, label = "能量刺激" }, { id = 51690, label = "狂舞殘殺" } },
                defensive = { { id = 31224, label = "暗影披風" }, { id = 5277, label = "閃避" }, { id = 185311, label = "赤紅藥瓶" } },
            },
            [261] = {
                name = "敏銳",   -- 至暗之夜敏銳不再用割裂
                burst = { { id = 121471, label = "暗影之刃" }, { id = 185313, label = "暗影之舞" } },
                defensive = { { id = 31224, label = "暗影披風" }, { id = 5277, label = "閃避" }, { id = 185311, label = "赤紅藥瓶" } },
            },
        },
    },

    MONK = {
        -- 點穴只有点了穴位攻擊（450432）才会移除狂暴；没点时点格子只会把怪定住，所以要求学会该天赋
        purge = { { id = 115078, types = { Enrage = true }, requires = 450432 } },
        specs = {
            [268] = {
                name = "釀酒",
                burst = { { id = 132578, label = "玄牛" }, { id = 325153, label = "爆炸酒桶" } },
                defensive = { { id = 115203, label = "石形絕釀" }, { id = 322507, label = "天尊絕釀" } },
            },
            [269] = {
                name = "御風",
                -- 至暗之夜：登峰造極取代了風火雷電
                burst = { { id = 1249625, label = "登峰造極" }, { id = 123904, label = "白虎" } },
                defensive = { { id = 115203, label = "石形絕釀" }, { id = 122470, label = "乾坤挪移" } },
            },
            [270] = {
                name = "織霧",
                burst = { { id = 322118, label = "玉蛟" }, { id = 325197, label = "赤吉" } },
                defensive = { { id = 115203, label = "石形絕釀" }, { id = 122783, label = "祛魔訣" } },
                focus = {
                    { ids = { 116670 }, label = "生氣" },          -- 生氣勃勃
                    { ids = { 115151 }, label = "迷霧" },          -- 回生迷霧
                    { ids = { 115450 }, label = "袪病", dispel = true },   -- 化毒袪病
                },
            },
        },
    },

    EVOKER = {
        -- 壓制咆哮（點了震懾才移除狂暴）是正前方扇形、不指定目标，没法按怪施放，不放进驱散一排
        purge = {},
        specs = {
            [1467] = {
                name = "破滅",
                -- 火焰之息的持续伤害只在塑焰者流派重要，不列
                burst = { { id = 375087, label = "龍之怒" } },
                defensive = { { id = 363916, label = "黑曜鱗片" } },
            },
            [1468] = {
                name = "護存",
                burst = { { id = 370537, label = "靜滯" }, { id = 359816, label = "夢境飛翔" } },
                defensive = { { id = 363916, label = "黑曜鱗片" } },
                focus = {
                    { ids = { 361469 }, label = "烈焰" },          -- 生命烈焰
                    { ids = { 366155 }, label = "逆轉" },
                    { ids = { 360823 }, label = "自然化", dispel = true },   -- 魔法、毒
                    { ids = { 374251 }, label = "灼焚", dispel = true },   -- 灼焚之焰（天赋）：流血、毒、诅咒、疾病
                },
            },
            [1473] = {
                name = "強化",
                burst = { { id = 403631, label = "亙古吐息" } },
                defensive = { { id = 363916, label = "黑曜鱗片" } },
            },
        },
    },
    PRIEST = {
        purge = { { id = 528, types = { Magic = true } } },   -- 驅散魔法；群體驅魔是地面目标，不收
        specs = {
            [256] = {
                name = "戒律",
                burst = { { id = 472433, label = "佈道" }, { id = 421453, label = "終極懺罪" }, { id = 10060, label = "注入能量" } },
                defensive = { { id = 19236, label = "絕望禱言" }, { id = 33206, label = "痛苦鎮壓" } },
                focus = {
                    { ids = { 2061 }, label = "快速" },            -- 快速治療
                    { ids = { 17 }, label = "盾" },                -- 真言術：盾
                    { ids = { 47540 }, label = "懺悟" },           -- 对队友放是治疗
                    { ids = { 527 }, label = "驅淨", dispel = true },   -- 驅淨術：魔法、疾病（疾病要天赋）
                },
            },
            [257] = {
                name = "神聖",
                burst = { { id = 200183, label = "神化" }, { id = 64843, label = "神聖禮頌" } },
                defensive = { { id = 19236, label = "絕望禱言" }, { id = 47788, label = "守護聖靈" } },
                focus = {
                    { ids = { 2061 }, label = "快速" },
                    { ids = { 2050 }, label = "寧" },              -- 聖言術：寧
                    { ids = { 33076 }, label = "禱言" },           -- 癒合禱言
                    { ids = { 527 }, label = "驅淨", dispel = true },
                },
            },
            [258] = {
                name = "暗影",
                -- 虛無形態和黑暗異變是同一格二选一的天赋，取学会的那个
                burst = { { id = 228260, label = "虛無形態" }, { id = 391109, label = "黑暗異變" }, { id = 10060, label = "注入能量" } },
                defensive = { { id = 47585, label = "影散" }, { id = 19236, label = "絕望禱言" } },
                dots = {
                    { cast = 34914, aura = 34914 },                       -- 吸血之觸
                    { cast = 589, aura = 589, requires = 1279350 },       -- 暗言術：痛：只有點了喚醒夢魘才要手动上（悲慘會由吸血之觸帶上）
                },
            },
        },
    },

    SHAMAN = {
        -- 淨魔術／強效淨魔術是二选一的天赋，取学会的那个
        purge = { { id = 378773, types = { Magic = true } }, { id = 370, types = { Magic = true } } },
        specs = {
            [262] = {
                name = "元素",
                burst = { { id = 114050, label = "卓越術" }, { id = 191634, label = "風暴守護者" } },
                defensive = { { id = 108271, label = "星界轉移" } },
                dots = { { cast = 470411, aura = 188389 } },   -- 烈焰震擊
            },
            [263] = {
                name = "增強",
                -- 烈焰震擊由電光烈焰帶上，不列
                burst = { { id = 384352, label = "末日之風" }, { id = 114051, label = "卓越術" } },
                defensive = { { id = 108271, label = "星界轉移" } },
            },
            [264] = {
                name = "恢復",
                burst = { { id = 108280, label = "療癒之潮" }, { id = 114052, label = "卓越術" }, { id = 98008, label = "靈魂連結" } },
                defensive = { { id = 108271, label = "星界轉移" } },
                focus = {
                    { ids = { 77472 }, label = "治療波" },
                    { ids = { 61295 }, label = "激流" },
                    { ids = { 77130 }, label = "淨化", dispel = true },   -- 淨化靈魂：魔法、诅咒（诅咒要天赋）
                },
            },
        },
    },

    MAGE = {
        purge = { { id = 30449, types = { Magic = true } } },   -- 法術竊取
        specs = {
            [62] = {
                name = "秘法",
                burst = { { id = 365350, label = "秘法奔騰" }, { id = 321507, label = "魔導師之觸" } },
                defensive = { { id = 414658, label = "冰脈鎮體" }, { id = 45438, label = "寒冰屏障" }, { id = 235450, label = "稜彩屏障" } },
            },
            [63] = {
                name = "火焰",
                burst = { { id = 190319, label = "燃灼" }, { id = 153561, label = "隕石" } },
                defensive = { { id = 414658, label = "冰脈鎮體" }, { id = 45438, label = "寒冰屏障" }, { id = 235313, label = "熾炎屏障" } },
            },
            [64] = {
                name = "冰霜",
                burst = { { id = 205021, label = "冰霜射線" }, { id = 84714, label = "冰霜之球" } },
                defensive = { { id = 414658, label = "冰脈鎮體" }, { id = 45438, label = "寒冰屏障" }, { id = 11426, label = "寒冰護體" } },
            },
        },
    },

    WARLOCK = {
        purge = {},   -- 吞噬魔法是地獄獵犬的宠物技能，插件判断不了学没学会，不收
        specs = {
            [265] = {
                name = "痛苦",
                burst = { { id = 205180, label = "暗凝" }, { id = 442726, label = "惡意" }, { id = 1257052, label = "黑暗收割" } },
                defensive = { { id = 104773, label = "心志堅定" }, { id = 108416, label = "黑暗契約" } },
                dots = {
                    { cast = 980, aura = 980 },                                -- 痛苦
                    { cast = 172, aura = 146739, unless = 445465 },            -- 腐蝕術（點了枯萎就不用）
                    { cast = 445468, aura = 445474, requires = 445465 },       -- 枯萎
                },
            },
            [266] = {
                name = "惡魔學識",
                -- 末日是延迟伤害、不是持续伤害，不列
                burst = { { id = 265187, label = "惡魔暴君" }, { id = 1276672, label = "末日守衛" } },
                defensive = { { id = 104773, label = "心志堅定" }, { id = 108416, label = "黑暗契約" } },
            },
            [267] = {
                name = "毀滅",
                burst = { { id = 1122, label = "煉獄火" }, { id = 442726, label = "惡意" } },
                defensive = { { id = 104773, label = "心志堅定" }, { id = 108416, label = "黑暗契約" } },
                dots = {
                    { cast = 348, aura = 157736, unless = 445465 },            -- 獻祭（點了枯萎就不用）
                    { cast = 445468, aura = 445474, requires = 445465 },       -- 枯萎
                },
            },
        },
    },
}
