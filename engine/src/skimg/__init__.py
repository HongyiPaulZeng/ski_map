"""ski_map engine: 雪场数据管线与判定引擎。

模块划分（见 docs/原型设计.md §11 与 docs/详细设计.md §1.2）：
- fetch_osm:   网络与缓存（唯一有网络的模块之一）
- normalize:   难度映射 / 简化 / 投影 / 覆盖层
- topo:        同名合并 / noding / 建图 / 连通性预警
- package:     组装雪场包 package.json
- basemap:     DEM 下载 / hillshade / 裁切
- locate:      判定状态机（纯函数，无 IO）
- route:       A* 寻路
- replay:      GPX 回放 / 指标
- cli:         build / golden / replay 子命令
"""

__version__ = "0.1.0"
