# w1/安全补丁 · 7 张（2026-12-07 归档）

> 实验：`实验记录/W1-7-安全补丁与内核生效.md`
> 命名规则：`序号-证明了什么.png`，序号 = 操作顺序。

| 文件名 | 这张图证明了什么 |
|---|---|
| `01-先看清要打什么-updateinfo列出21行其中内核族11个.png` | `dnf updateinfo list --security` 输出 **21 行**，其中内核相关 **11 个**（版本全是 `5.10.134-20.3`）。**这是 02 的局部放大**——原图见 02 |
| `02-打补丁前包数599-与升级事务Installing六行Upgrading.png` | 一张图装了三件事：`rpm -qa \| wc -l` = **599**（基线）、`updateinfo` 完整 21 行、`upgrade-minimal` 的 `Installing:` 6 行 + `Upgrading:` 开头 |
| `03-打完后uname仍是20.2-已装未生效.png` | **本实验最重要的一张**。屏幕上刚才还是 `Complete!`，紧接着 `uname -r` 仍是 **20.2** —— "装到磁盘"和"已生效"当场分开 |
| `04-重启后uname变20.3-内核已生效.png` | 重启后 `uname -r` → `5.10.134-20.3`。上方残留 `Last login: Mon Dec 7 15:15:24 from 100.104.80.22`，证明这是**重启后的新会话** |
| `05-rpm-q-kernel新旧内核并存20.2与20.3.png` | 磁盘上两个内核并存：`20.2` 与 `20.3`。旧内核不会被自动删，留给 GRUB 救援 |
| `06-包总数605-比补丁前多6个与Installing六行对上.png` | `rpm -qa \| wc -l` = **605**。599 → 605 = **+6**，与 `Installing:` 的 6 行严格对账 |
| `07-updateinfo缓存文件本体-solvx与xml-gz.png` | `find /var/cache/dnf -name '*updateinfo*' -ls` 的结果：`solvx` 与 `updateinfo.xml.gz` 的真实路径、大小、时间戳（`Dec 7 14:56`）。证明"`updateinfo` 读的是本地缓存文件，不是每次联网查" |

## 三处已经核对出的结论（写进手册和实验记录了）

1. **21 这个总数是对的**，但"内核全家桶 12 个"是错的，**实际 11 个**（`kernel` / `kernel-core` / `kernel-devel` / `kernel-headers` / `kernel-modules` / `kernel-modules-extra` / `kernel-tools` / `kernel-tools-libs` / `perf` / `python3-perf` / `bpftool`）。
2. **`Installing:` 的 6 行里有一个不在公告列表中的包**：`kernel-modules-internal`。它是依赖，公告里没有它。所以「公告 21 个 + 依赖 1 个 = 事务 22 个」，其中 6 个新装、16 个升级。
3. **`rpm -qa | wc -l` 的 599 和 605 都在图里**（02 和 06），对账链完整闭合。

## 图与文字的对应关系

| 实验记录章节 | 用哪张图 |
|---|---|
| §一.1 记基线 | `02`（599 那行） |
| §一.2 先看清要打什么 | `01`（放大版）/ `02`（完整版） |
| §一.3 执行 | `02`（Installing/Upgrading 部分） |
| §一.5 重启前 uname 没变 | `03` |
| §一.6 重启后 uname 变了 | `04` |
| §一.7 新旧内核并存 | `05` |
| §一.8 包数对账 | `06` |
| §一.9（新增）缓存文件在哪 | `07` |

> 原始未改名文件保留在 `w1/中转/`，确认无误后可删。
