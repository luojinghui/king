// Sample boards ported from the prototype's buildBoards() (design/v7/index.html), as board JSON.
// Embedded as a string so the test target needs no resource declaration in Package.swift.
// The flow board also carries an unknown node kind ("shape") to exercise lossless round-trips.

let sampleBoardsJSON = #"""
{
  "产品构思.kcanvas": {
    "format": "king.board",
    "version": 1,
    "kind": "canvas",
    "camera": {
      "x": 60,
      "y": 80,
      "z": 0.8
    },
    "nodes": [
      {
        "id": "t1",
        "k": "text",
        "x": 0,
        "y": 40,
        "w": 320,
        "t": "产品构思",
        "sub": "一个想法展开多条分支 —— 每个分组是一条思路"
      },
      {
        "id": "i1",
        "k": "idea",
        "x": 0,
        "y": 330,
        "t": "文档即卡片",
        "sub": "King v7 核心想法"
      },
      {
        "id": "fA",
        "k": "frame",
        "x": 360,
        "y": 0,
        "w": 820,
        "h": 330,
        "title": "分支 A · 文库与画廊",
        "color": "blue"
      },
      {
        "id": "c1",
        "k": "card",
        "x": 390,
        "y": 40,
        "ref": {
          "scope": "library",
          "id": "1F545D2C-E12C-54C7-8461-02B6740199E3",
          "path": "产品设计/2026/v7 改造方案.md"
        }
      },
      {
        "id": "c2",
        "k": "card",
        "x": 640,
        "y": 40,
        "ref": {
          "scope": "library",
          "id": "4C2E5969-AD58-53A7-AE65-5E36D7A8EC1C",
          "path": "产品设计/2026/素材"
        }
      },
      {
        "id": "s1",
        "k": "sticky",
        "x": 900,
        "y": 60,
        "t": "目录是空间，\n文档是卡片。",
        "color": "yellow"
      },
      {
        "id": "fC",
        "k": "frame",
        "x": 1240,
        "y": 0,
        "w": 470,
        "h": 330,
        "title": "分支 C · 待验证",
        "color": "amber"
      },
      {
        "id": "s2",
        "k": "sticky",
        "x": 1265,
        "y": 50,
        "t": "画板里引用的文件被修改后，卡片是否保留历史版本？",
        "color": "pink"
      },
      {
        "id": "s3",
        "k": "sticky",
        "x": 1490,
        "y": 110,
        "t": "项目文件引用：原文件更新后同步，带来源标记",
        "color": "green"
      },
      {
        "id": "fB",
        "k": "frame",
        "x": 360,
        "y": 410,
        "w": 1420,
        "h": 360,
        "title": "分支 B · 画板引用文件",
        "color": "violet"
      },
      {
        "id": "h1",
        "k": "html",
        "x": 390,
        "y": 450,
        "ref": {
          "scope": "library",
          "id": "BECF16DF-C76B-5AC1-9F5A-6B09E8FCEBAD",
          "path": "产品设计/2026/landing.html"
        }
      },
      {
        "id": "c3",
        "k": "card",
        "x": 800,
        "y": 455,
        "ref": {
          "scope": "library",
          "id": "C535EB13-AA85-5526-994C-A858F028C43A",
          "path": "产品设计/2026/tokens.json"
        }
      },
      {
        "id": "c4",
        "k": "card",
        "x": 1050,
        "y": 455,
        "ref": {
          "scope": "library",
          "id": "E07B22BB-7058-57E8-BC46-1E0D28665841",
          "path": "产品设计/2026/架构说明.pdf"
        }
      },
      {
        "id": "c5",
        "k": "card",
        "x": 1290,
        "y": 455,
        "ref": {
          "scope": "library",
          "id": "680881A0-8732-5F75-94F6-9FDE11D6EADA",
          "path": "产品设计/2026/调研/访谈录音整理.txt"
        }
      },
      {
        "id": "c6",
        "k": "card",
        "x": 1540,
        "y": 455,
        "ref": {
          "scope": "project",
          "project": "P-xy-web",
          "path": "docs/设计规范.md"
        }
      }
    ],
    "edges": [
      {
        "id": "e1",
        "a": "i1",
        "b": "fA",
        "l": "分支 A"
      },
      {
        "id": "e2",
        "a": "i1",
        "b": "fB",
        "l": "分支 B"
      },
      {
        "id": "e3",
        "a": "fA",
        "b": "fC",
        "l": "疑问",
        "dash": true
      },
      {
        "id": "e4",
        "a": "h1",
        "b": "c3",
        "l": "依赖 tokens"
      },
      {
        "id": "e5",
        "a": "c3",
        "b": "c4",
        "l": "引用",
        "dash": true
      }
    ]
  },
  "路线规划.kflow": {
    "format": "king.board",
    "version": 1,
    "kind": "flow",
    "camera": {
      "x": 0,
      "y": 0,
      "z": 1
    },
    "nodes": [
      {
        "id": "m1",
        "k": "mind",
        "x": 0,
        "y": 0,
        "dir": "right",
        "title": "v7 范围",
        "color": "blue",
        "tree": {
          "id": "m15",
          "t": "King v7",
          "c": [
            {
              "id": "m4",
              "t": "文库",
              "c": [
                {
                  "id": "m1",
                  "t": "目录树",
                  "c": []
                },
                {
                  "id": "m2",
                  "t": "卡片画廊",
                  "c": []
                },
                {
                  "id": "m3",
                  "t": "置顶 / 颜色",
                  "c": []
                }
              ]
            },
            {
              "id": "m8",
              "t": "画板",
              "c": [
                {
                  "id": "m5",
                  "t": "无限画板",
                  "c": []
                },
                {
                  "id": "m6",
                  "t": "图解画板",
                  "c": []
                },
                {
                  "id": "m7",
                  "t": "文件引用",
                  "c": []
                }
              ]
            },
            {
              "id": "m11",
              "t": "项目",
              "c": [
                {
                  "id": "m9",
                  "t": "目录大纲",
                  "c": []
                },
                {
                  "id": "m10",
                  "t": "复制到文库",
                  "c": []
                }
              ]
            },
            {
              "id": "m14",
              "t": "设置",
              "c": [
                {
                  "id": "m12",
                  "t": "主题风格",
                  "c": []
                },
                {
                  "id": "m13",
                  "t": "文库位置",
                  "c": []
                }
              ]
            }
          ]
        }
      },
      {
        "id": "f1",
        "k": "flow",
        "x": 600,
        "y": 0,
        "title": "拖入文件",
        "color": "rose",
        "flow": {
          "nodes": [
            {
              "id": "a",
              "k": "start",
              "x": 0,
              "y": 62,
              "w": 110,
              "h": 40,
              "t": "拖入文件"
            },
            {
              "id": "b",
              "k": "dec",
              "x": 150,
              "y": 52,
              "w": 120,
              "h": 60,
              "t": "落点？"
            },
            {
              "id": "c",
              "k": "proc",
              "x": 320,
              "y": 0,
              "w": 160,
              "h": 44,
              "t": "复制到所在目录"
            },
            {
              "id": "d",
              "k": "proc",
              "x": 320,
              "y": 120,
              "w": 160,
              "h": 44,
              "t": "复制到画板附件"
            },
            {
              "id": "e",
              "k": "proc",
              "x": 530,
              "y": 120,
              "w": 140,
              "h": 44,
              "t": "创建引用卡片"
            },
            {
              "id": "f",
              "k": "end",
              "x": 540,
              "y": 0,
              "w": 120,
              "h": 44,
              "t": "打开并高亮"
            }
          ],
          "edges": [
            [
              "a",
              "r",
              "b",
              "l"
            ],
            [
              "b",
              "t",
              "c",
              "l",
              "文库"
            ],
            [
              "b",
              "b",
              "d",
              "l",
              "画板"
            ],
            [
              "c",
              "r",
              "f",
              "l"
            ],
            [
              "d",
              "r",
              "e",
              "l"
            ],
            [
              "e",
              "t",
              "f",
              "b"
            ]
          ]
        }
      },
      {
        "id": "q1",
        "k": "seq",
        "x": 600,
        "y": 330,
        "title": "引用到画板",
        "color": "violet",
        "seq": {
          "parts": [
            "用户",
            "画板",
            "FileService",
            "文库"
          ],
          "msgs": [
            [
              0,
              1,
              "拖入 a.pdf"
            ],
            [
              1,
              2,
              "copy(a.pdf, 附件/)"
            ],
            [
              2,
              3,
              "写入文件"
            ],
            [
              3,
              2,
              "url",
              true
            ],
            [
              2,
              1,
              "fileRef",
              true
            ],
            [
              1,
              1,
              "addCard(ref)"
            ],
            [
              1,
              0,
              "高亮新卡片",
              true
            ]
          ]
        }
      },
      {
        "id": "s1",
        "k": "sticky",
        "x": 0,
        "y": 540,
        "t": "思维导图、流程图、时序图在同一张画布上，可以互相连线，也能嵌入文件卡片。",
        "color": "yellow"
      },
      {
        "id": "c1",
        "k": "card",
        "x": 240,
        "y": 520,
        "ref": {
          "scope": "library",
          "id": "1F545D2C-E12C-54C7-8461-02B6740199E3",
          "path": "产品设计/2026/v7 改造方案.md"
        }
      },
      {
        "id": "x1",
        "k": "shape",
        "x": 10,
        "y": 20,
        "shape": "ellipse",
        "future": {
          "a": [
            1,
            2.5,
            null
          ]
        }
      }
    ],
    "edges": [
      {
        "id": "e1",
        "a": "m1",
        "b": "f1",
        "l": "细化",
        "dash": true
      },
      {
        "id": "e2",
        "a": "f1",
        "b": "q1",
        "l": "展开调用"
      },
      {
        "id": "e3",
        "a": "c1",
        "b": "m1",
        "l": "依据",
        "dash": true
      }
    ]
  }
}
"""#
