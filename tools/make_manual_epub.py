#!/usr/bin/env python3
"""Build the bundled 《食用指北》 EPUB (v1.4.1) and its cover/demo assets.

The generated EPUB is committed at
entry/src/main/resources/rawfile/manual_shizhi_zhibei.epub and is imported into
the bookshelf on first launch / refreshes the bundled manual in place on upgrade.
"""
from __future__ import annotations

import hashlib
import html
import io
import re
import zipfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
RAW_OUT = ROOT / "entry/src/main/resources/rawfile/manual_shizhi_zhibei.epub"
REPORT_OUT = ROOT / "docs/MANUAL_EPUB_REPORT.json"
ICON = ROOT / "entry/src/main/resources/base/media/app_icon.png"
FONT_REG = "C:/Windows/Fonts/msyh.ttc"
FONT_BOLD = "C:/Windows/Fonts/msyhbd.ttc"
ZIP_DATE = (2026, 12, 25, 0, 0, 0)


def esc(value: str) -> str:
    return html.escape(value, quote=False)


def p(value: str) -> str:
    return f"<p>{esc(value)}</p>"


def raw(value: str) -> str:
    return f"<p>{value}</p>"


def h2(anchor: str, value: str) -> str:
    return f'<h2 id="{anchor}">{esc(value)}</h2>'


def bullets(items: list[str]) -> str:
    return "<ul>" + "".join(f"<li>{esc(item)}</li>" for item in items) + "</ul>"


def pre(value: str) -> str:
    return f"<pre>{esc(value)}</pre>"


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(FONT_BOLD if bold else FONT_REG, size)


def draw_centered(draw: ImageDraw.ImageDraw, y: int, text: str, size: int, fill: str,
                  bold: bool = False, width: int = 900) -> int:
    f = font(size, bold)
    box = draw.textbbox((0, 0), text, font=f)
    x = (width - (box[2] - box[0])) // 2 - box[0]
    draw.text((x, y), text, font=f, fill=fill)
    return box[3] - box[1]


def make_cover() -> bytes:
    width, height = 900, 1280
    image = Image.new("RGB", (width, height), "#F5EEE7")
    draw = ImageDraw.Draw(image)
    # Decorative bands and top accent
    draw.rectangle((0, 0, width, 24), fill="#A96068")
    draw.rounded_rectangle((54, 64, width - 54, height - 64), radius=44, fill="#FFFBF7",
                           outline="#E6D5CB", width=3)
    icon = Image.open(ICON).convert("RGBA").resize((300, 300), Image.Resampling.LANCZOS)
    mask = Image.new("L", (300, 300), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, 300, 300), radius=68, fill=255)
    image.paste(icon, ((width - 300) // 2, 150), mask)
    draw_centered(draw, 520, "食用指北", 150, "#3A2B27", True)
    draw_centered(draw, 740, "みゃー姉 · 电子书阅读器", 48, "#6C554D")
    draw.line((220, 835, width - 220, 835), fill="#D8BEB4", width=3)
    draw_centered(draw, 882, "使用手册", 54, "#A96068", True)
    draw_centered(draw, 975, "阅读 · 弹注 · 批注 · 注音 · 图片 · 转 TXT · 拆分", 30, "#7D655C")
    draw_centered(draw, 1080, "版本 1.4.1", 34, "#A96068", True)
    draw_centered(draw, 1150, "离线 · 本地数据 · 无广告", 26, "#9B877E")
    out = io.BytesIO()
    image.save(out, "JPEG", quality=88, optimize=True)
    return out.getvalue()


def make_icon_demo() -> bytes:
    icon = Image.open(ICON).convert("RGBA").resize((512, 512), Image.Resampling.LANCZOS)
    out = io.BytesIO()
    icon.save(out, "PNG", optimize=True)
    return out.getvalue()


COVER = """<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="zh-CN" xml:lang="zh-CN">
<head><title>封面</title><link rel="stylesheet" type="text/css" href="../styles/book.css"/></head>
<body epub:type="cover">
<h1 id="cover-title">食用指北</h1>
<p class="center"><img alt="《食用指北》封面：みゃー姉电子书阅读器使用手册 v1.4.1" src="../images/cover.jpg"/></p>
</body></html>
"""


def ch01() -> str:
    parts = [
        '<h1 id="ch01">开始之前</h1>',
        p("欢迎来到《食用指北》——这是内置于「みゃー姉」电子书阅读器的使用手册。它本身也是一本 EPUB，可以像普通书一样阅读、搜索、加书签和批注。当前手册版本：1.4.1。"),
        h2("ch01-start", "第一次使用"),
        p("应用首次启动时会把这本手册放入默认书架；升级到新版本时会刷新这本内置手册的内容，同时保留你给手册添加的高亮、批注和书签。删除后不会再次自动添加。"),
        p("整个应用离线工作：不申请网络权限，不上传数据。书架、进度、书签、批注、统计和设置都保存在本机。"),
        h2("ch01-shelf", "书架与导入"),
        p("点击书架上的“导入”可以选择一个或多个电子书；同一批也可以同时选择图片附件。图片附件会随同批的书籍一起保存，并在匹配相对路径时显示。相同 SHA-256 内容的书只会加入一次。"),
        p("书架可以切换网格/列表、切换排序；顶部搜索框按书名或作者过滤；文件夹筛选行可以按文件夹或“未分类”筛选。长按一本书可打开书籍详情：选择文件夹、修改标签、查看文件信息、开始阅读、导出书本、转 TXT 或拆分。点“多选”后可以批量转换、批量拆分、移动文件夹、导出或删除。"),
        p("点“设置”可以管理缓存、导出/导入用户数据备份、修改阅读默认设置并查看统计。"),
        h2("ch01-reader", "阅读界面速览"),
        p("阅读页顶部从左到右是“返回”、书名/章节标题和“日间”“护眼”“设置”按钮。底部信息行显示当前章节、页码、进度百分比和格式；下方的进度条用强调色表示阅读进度。"),
        p("页面底部有“上一页”“＋书签”“下一页”三个大按钮。最底部是两行工具按钮：目录、书签、批注、搜索、设置、转 TXT、拆分、BGM、朗读。屏幕较宽时这些按钮会排成一行。"),
        p("“朗读”目前没有接入系统语音引擎，点击后会明确提示 TTS 未接入；不会静默失败。"),
        h2("ch01-settings", "阅读设置"),
        p("点击阅读页右上角“设置”（或底部“设置”）打开阅读设置面板。字号、行距、边距按钮以“－/＋”逐级调整；字体、对齐和翻页动画按钮每点一次切换到下一种并在按钮文字上立即显示当前值。"),
        p("主题包含羊皮纸、纯白、护眼绿、夜间和自定义。自定义可以填写 #RRGGBB 背景色、文字色并预览；应用后正文、工具栏和背景一起变化。顶部“日间/护眼”可快捷切换。"),
        p("“首行缩进”“双栏（宽屏/横屏时生效）”是开关。双栏只在阅读区宽度达到 640vp 以上时生效。翻页动画可选无、淡入、平移，默认平移；无论选哪种，点下一页都会同步先换页，动画失败不会阻止翻页。旧版保存的无动画设置升级后会自动迁移为平移，仍可在设置中手动改回。"),
        h2("ch01-v141", "v1.4.1 行间图片、注标与手势"),
        p("行间图片：EPUB/HTML 段落中的小图保留在文字流中，不再移到段末另起一行；按原始宽高比和字体相对尺寸缩放，支持居中、基线、底部等对齐。段间大图继续独立居中，按可用宽高等比适配。"),
        p("注标：带脚注链接的图片注标和文字注标都可点击；图片注标按正文一个字的大小行内显示，不再出现“长按图片操作”说明。点击后在注标附近展开主题化注释卡片，上一条/下一条与关闭操作保留；列表形式的脚注正文会保留项目符号。"),
        p("手势：点击阅读区左侧上一页、右侧下一页，中间显示/隐藏菜单；水平滑动不限制起手区域，左滑下一页、右滑上一页，系统左右边缘保留给返回手势。轻微抖动、斜向拖动和滑动后的重复点击不会误触发翻页或菜单；长按选字后拖动选择柄不会翻页或清空选区。"),
        p("翻页动画：默认使用 200ms 整页平移；下一页从右侧向左进入，上一页从左侧向右进入。页码、内容和进度先同步更新，快速连续翻页不用等待动画结束。"),
        p("自测方法：在阅读页分别轻点左、中、右三分之一，向左或向右滑，斜向慢拖和快速轻扫，再长按正文拖选文字；检查翻页方向、菜单、选区和注释是否对应。第四章还包含一张行内小图示例。"),
        h2("ch01-v140", "v1.4.0 阅读功能速览"),
        p("阅读进度按全书可读字数精确记录并防抖保存：旋转屏幕、分屏、修改字号或行距后会按同一字符位置重新分页，不再按旧页码或内容块首页恢复。长段落可以跨页续排，批注、书签和搜索仍使用原文偏移。"),
        p("阅读页可左右滑动翻页（可在设置中关闭或调整灵敏度），单击阅读区中央可隐藏/显示上下工具栏；重新进入阅读页时工具栏默认显示。触摸正文、翻页、滑动会刷新无操作计时。"),
        p("阅读时间只有应用在前台、阅读页可见且未超过空闲阈值时才累计，按天与按书保存；离开阅读页、切换到后台时立即结算。阅读设置可切换 0/15/30/60/120/300/600 秒空闲阈值。"),
        p("图片按解析出的真实宽高显示：小图按内联阈值缩小为小尺寸显示，大图在可用宽高内等比适配，无法读取尺寸时使用安全默认高度。长按图片的保存、相册、分享等菜单保留。"),
        p("设置页“阅读统计”新增“打开统计图表 · 导出记录”：可按 7 天/30 天/全部/自定义日期查看日字数或日时长，切换堆叠柱状图/折线图与直线/平滑曲线，点击图例筛选书籍，并导出当前范围的 CSV/JSON 阅读记录。"),
        p("底部工具新增 BGM：可导入本地音频到应用沙箱，支持多首播放、删除确认、上一首/下一首、列表/单曲/顺序循环、音量和淡入淡出。离开阅读页或进入后台默认暂停；应用不申请后台音频权限，TTS 仍未实现。"),
        p("TXT 转换与按节点拆分新增空行清理选项：保留原文、删除所有空行、或每处限制连续空行数；只作用于本次输出，不修改原书、进度、书签、批注或拆分节点边界。"),
        p("说明：图片纯色/透明边框裁剪设置项已出现在阅读设置中，但本版本尚未接入实际像素裁剪，会安全回退到正常显示；空行清理的预览确认对话框也将在后续版本完善。"),
    ]
    return "\n".join(parts)


def ch02() -> str:
    return "\n".join([
        '<h1 id="ch02">阅读与导航</h1>',
        h2("ch02-nav", "目录、书签与搜索"),
        p("点“目录”打开目录面板：可以切换树形/列表显示；点击条目会跳到对应章节与内容块。目录来自 EPUB 的 nav/NCX 或 HTML 标题/TXT 章节正则。"),
        p("在“＋书签”添加的当前页书签会记录章节和首个内容块；“书签”面板按时间列出，可点击跳转或删除。"),
        p("“搜索”在当前书籍全文里查找，最多显示 500 条；结果包含章节与上下文摘录，点击直接跳转。搜索是异步分批进行的，可以取消；搜索范围只包含正文基础文字，不包含 ruby 小字注音。"),
        h2("ch02-page", "翻页、章节切换与双栏"),
        p("点击“下一页”/“上一页”会按内容块分页移动。到达章节末尾时点下一页会进入下一章；回到开头时点上一页会去上一章末尾。页码、顶部标题和进度会一起更新。"),
        p("分页基于实际阅读区大小、字号、行距、页边距和段落间距估算；改变字号、横竖屏、窗口比例后按可读字符位置自动重排，并停留在同一逻辑字符位置。每次翻页回到页首。分页按字符片段跨页续排：长段落可以延续到下一页或下一栏，不会独占整页，也不会丢失或重复文字。"),
        p("如果一页内容比屏幕短，它会从阅读区顶部开始排列，不会在屏幕中间浮动。"),
        h2("ch02-stats", "阅读统计与备份"),
        p("阅读时长和字数按有效时间累计：只有应用在前台、阅读页可见且未超过空闲阈值时才计时，并按天与按书保存。阅读器每秒刷新并在翻页、离开或切到后台时强制结算；启动手机刚打开页面时的初始页面算作本次阅读字数。"),
        p("设置页和批注面板提供“导出 JSON 备份”“导入 JSON 恢复”。备份包含设置、进度、书签、批注、统计和拆分节点配置，不包含书籍原文件；重新导入相同文件后会按内容哈希匹配到原来的记录。"),
    ])


def ch03() -> str:
    return "\n".join([
        '<h1 id="ch03">注音、弹注与批注</h1>',
        h2("ch03-ruby", "ruby 注音"),
        p("下面词语的注音会以小字显示在基础文字上方，基础文字仍按正常字号排列："),
        raw('<p class="center"><ruby>幻想杀手<rt>Imagine Breaker</rt></ruby>　'
            '<ruby>妹妹<rt>Soror</rt></ruby>　<ruby>読書<rt>どくしょ</rt></ruby></p>'),
        p("说明：当前界面把 ruby 以“注音小字在上、基础文字在下”的排版展示；含 ruby 的段落使用专用排版，因此这些段落不支持长按选字/高亮批注，其他普通段落不受影响。ruby 不参与全文搜索的匹配文字。转 TXT 时会在基础文字后用全角括号写入注音，例如：幻想杀手（Imagine Breaker）。"),
        h2("ch03-notes", "弹注（脚注）实际展示"),
        raw("<p>下面有三个可以点击的注号：第一个<sup><a epub:type=\"noteref\" href=\"#fn1\">[1]</a></sup>，"
            "第二个<sup><a epub:type=\"noteref\" href=\"#fn2\">[2]</a></sup>，"
            "第三个<sup><a epub:type=\"noteref\" href=\"#fn3\">[3]</a></sup>。点任意一个会在注标附近展开注释卡片；"
            "卡片里可以用“上一条/下一条”切换，标题和正文会一起更新；点卡片外或“关闭”回到阅读。</p>"),
        p("注释内容默认插入书中：生成 TXT 时会写在注号的位置，而不是堆在文末；如果关闭“包含注释”开关，则移除注号并保留正文（注释内容不输出）。"),
        h2("ch03-annotations", "批注：高亮、下划线、笔记"),
        p("下面三段是预置批注示例。它们只是写在应用数据里的示例，你可以在“批注”面板删除，也可以照下面的方法自己添加。"),
        p("这一句中的“高亮由《食用指北》预置”带有淡红色背景，点击底部“批注”列表可以找到它并回到这里。"),
        p("这一句中的“下划线由《食用指北》预置”带有下划线，与高亮一起演示两种不同的标记样式。"),
        p("这一句中的“笔记由《食用指北》预置”带有一条备注，段落下方会显示以 ✎ 开头的摘录。"),
        p("自己添加批注：在普通正文段落中长按并拖选文字，松开后出现“高亮 / 下划线 / 笔记”三个菜单项。选择类型后可以调整选中的连续文字、填写备注，再点击“保存批注”。批注面板支持删除、导出和导入；点击任意批注会跳回原文。含 ruby 的段落改用专用排版，暂不支持这项选区批注。"),
        p("导出备份后，重新导入同一本书（内容哈希相同）可以恢复批注；自动修复定位失败时会保留原注号，在本章末尾生成“【注释】”区块，并计入转换报告的注释定位失败数量。"),
        p("批注颜色：批注编辑层提供六种颜色——玫红、杏橙、明黄、草绿、湖蓝、淡紫。新建批注时点选色点即可；已有批注可在底部的批注面板里点击每条卡片上的色点随时改色。高亮使用该颜色的半透明背景，下划线使用该颜色本身，没有颜色字段的旧批注默认玫红。"),
        '<aside epub:type="footnote" id="fn1">1. 这是第一条弹注：注释内容来自同一份 XHTML 的 aside，id 为 fn1。</aside>',
        '<aside epub:type="footnote" id="fn2">2. 第二条弹注：点击注号后，阅读器会优先打开注释弹层，而不是跳到普通页面。</aside>',
        '<aside epub:type="footnote" id="fn3">3. 第三条弹注：弹层顶部的“上一条/下一条”可以在注释之间切换。</aside>',
    ])


def ch04() -> str:
    return "\n".join([
        '<h1 id="ch04">图片、长按与查看</h1>',
        h2("ch04-image", "图片示例与长按菜单"),
        p("本手册中嵌入了一张示例图片（应用图标）。请翻到下面图片处试一试："),
        raw('<p>行内小图示例：正文中的小图标<img alt="行内小图标" src="../images/icon-demo.png" style="display:inline;height:1.15em;width:1.15em;vertical-align:middle"/>与文字保持在同一行，并随字号等比缩放。</p>'),
        '<p class="center"><img alt="应用图标：图片长按演示" src="../images/icon-demo.png"/></p>',
        p("在阅读页长按这张图片会打开“图片操作”菜单（也可以点图片下方的说明文字打开同一个菜单）。可用操作有："),
        bullets([
            "保存图片到文件：打开系统保存选择器，选择位置后按字节复制原图。",
            "保存到相册：点“保存到相册”后，系统会弹出保存确认对话框；确认后应用把图片写入系统相册的图片流并提示“已保存到相册”，取消则提示“已取消保存到相册”。无需单独申请相册读写权限，不需要系统权限弹窗以外的授权。",
            "分享图片：点“分享图片”打开系统分享面板（Share Kit），选择要接收图片的应用。分享使用当前图片的沙箱文件 URI，并按扩展名提供精确的图片 UTD 类型（无法识别时回退通用图片类型）。系统面板是否真正发送由你选择的接收应用决定。",
            "查看大图：全屏查看，底部提供“－”“适应”“＋”按钮，当前缩放比例会显示；放大后可拖动图片，点“关闭”返回阅读。",
            "复制图片信息/路径：把文件名、原始地址、本地路径和说明写入文本剪贴板。",
            "复制图片地址/文件名：优先复制原始相对地址；data URI 则复制生成的文件名。",
        ]),
        p("相册保存说明：支持常见的 jpg、jpeg、png、gif、webp、bmp、heic、heif 图片扩展名；这个系统接口不能指定目标相册，每次保存都需要用户在系统确认框同意，图片会进入系统相册的默认图片流。SVG 等不支持的格式、系统拒绝或写入失败会明确提示，可改用“保存图片到文件”。"),
        p("OCR 识别文字目前仍未接入：菜单中标记“不可用”，点击会给出明确提示，不会伪造识别结果。"),
        h2("ch04-detail", "图片支持范围"),
        p("EPUB、CBZ、FB2/FBZ、HTML、Markdown（data URI 或同批附件）、DOCX、ODT、RTF、MOBI/AZW3（基础）解析出的图片会以图片块显示。图片在解析时提取到缓存；相对路径图片若来自 HTML/Markdown 而不是 EPUB，需要和文档在同一批多选导入。远程图片不会联网加载。"),
        p("CBZ 漫画点击图片可直接进入大图，长按也能打开图片操作菜单。SVG 等矢量图是否可显示取决于系统 Image 能力，不能保证所有 SVG 都能渲染或保存。"),
    ])


def ch05() -> str:
    return "\n".join([
        '<h1 id="ch05">转 TXT 与选项说明</h1>',
        p("“转 TXT”把解析器得到的结构化纯文本重新排版为 TXT，不会从屏幕抓文字。转换和按节点拆分输出共用同一套渲染规则。"),
        p("入口：书架多选后的“转 TXT”；阅读页底部的“转 TXT”；从首页“转换”进入转换中心并选择“转换为 TXT”。在转换中心勾选要转换的书，设置好选项后点底部“开始批量转换”。"),
        h2("ch05-options", "输出与源编码选项"),
        bullets([
            "输出编码：可选 UTF-8、UTF-8 with BOM、GBK、GB18030、UTF-16LE、UTF-16BE。选中 UTF-8 with BOM 会自动打开“输出 BOM”。",
            "源编码：默认自动检测；也可手动指定 UTF-8、GBK、GB18030、UTF-16LE、UTF-16BE。TXT/HTML 等文本源可手动覆盖，自动检测依据 BOM、UTF-8 严格校验、UTF-16 NUL 启发式以及 GBK/GB18030 校验。",
            "输出 BOM：只对 UTF-8 / UTF-16 生效；GBK、GB18030 不写 BOM。普通 UTF-8 可以自行打开或关闭 BOM。",
            "换行符：LF（仅换行）或 CRLF（回车+换行）。",
            "不可编码字符处理：选择 GBK 等编码时，无法编码的 emoji、扩展汉字等可按“替换为 ?”“跳过该字符”“报错中止”三种策略处理。GB18030 可以编码全部 Unicode 标量。",
        ]),
        h2("ch05-content", "文本内容与注释内联选项"),
        bullets([
            "包含书名/作者等元数据：在 TXT 开头输出书名、作者、格式、语言、出版等可用的元数据行。",
            "包含目录：在正文前输出按章节层级缩进的目录列表。",
            "包含注释（推荐）：把注释正文替换到原注号所在的位置，默认是（注：注释内容）；关闭后移除注号、仅保留正文，并且不输出注释内容。",
            "保留图片信息标记：在图片位置输出【图片：文件名或说明】这样的文字，便于重新导入时辨认图片占位；关闭后不会输出该标记。",
            "注释括号样式：可选（注：…）、[注：…]、【注：…】或自定义前后缀；下方“当前内联示例”会随选择更新。自定义时可在两个输入框填写前缀和后缀。",
            "章节分隔符：出现在章节之间，会自动在前后补空行；清空输入框则只用空行分隔。",
        ]),
        h2("ch05-effect", "实际效果示例"),
        p("假设原文中有一个注号、一个 ruby 注音和一张图片，选择默认选项时，TXT 中会呈现类似下面的效果："),
        pre("书名：示例书\n作者：作者\n格式：EPUB\n\n目录\n1. 第一章 开场\n\n第一章 开场\n\n正文里有一个注号（注：这是注释内容），继续读。\n幻想杀手（Imagine Breaker）的力量。\n【图片：示例插图】\n\n────────\n\n第二章 后续\n……"),
        p("注释定位失败时：保留原注号，在该章末尾追加【注释】区块，逐项标记（注释定位失败）；结果卡片会显示“注释定位失败”数量。"),
        h2("ch05-queue", "批量转换、取消与结果"),
        p("转换中心一次可以选择多本书，按队列顺序在后台异步转换。每个任务显示等待中、转换中、成功、失败或已取消；可以点“取消”停止当前批次，失败项可在完成后点“重试”。成功卡片显示输出路径、大小、编码、注释定位失败数、替换/跳过的字符数，并可“保存到用户选择的位置”。"),
        p("转换结果首先写入应用沙箱 filesDir/converted 下，文件名包含安全书名、时间戳和序号；通过系统保存选择器可以另存到用户选择的位置。"),
        h2("ch05-limits", "限制与注意"),
        p("PDF 未接入系统 PDF 能力，会明确提示“PDF 未实现/需系统能力”；CBZ、CBR、DJVU 是图片内容，不支持转 TXT。受支持的文本格式包括 EPUB2/3、TXT、HTML、Markdown、FB2/FBZ、非 DRM 的 MOBI/AZW3（基础）、RTF、DOCX、ODT。"),
        p("TXT 是无样式纯文本，不会保留字体、颜色、对齐或 CSS；不输出注释正文以外的 DOM；ruby 注音以基础文字后跟上全角括号的形式写入，例如幻想杀手（Imagine Breaker）。"),
    ])


def ch06() -> str:
    return "\n".join([
        '<h1 id="ch06">按节点拆分与选项说明</h1>',
        p("拆分把一本书按“节点”切成多个 TXT，同时复用解析、注释内联、编码和换行规则。入口：转换中心顶部的“按节点拆分 TXT”标签页（选书后点“打开拆分节点编辑器（首个选中书籍）”），或阅读页底部的“拆分”按钮（会带上当前阅读位置）。"),
        h2("ch06-nodes", "拆分节点是什么"),
        p("节点分两类：章节节点来自目录/标题；自由节点由你在编辑页创建。所有起点和终点都会吸附到规范化内容块边界，不会在段落内部切断；节点在执行时按文档位置排序，列表里的上移/下移只改变显示顺序和同位置节点的命名优先级，不会重排正文。"),
        h2("ch06-generators", "创建节点的方法与实际效果"),
        bullets([
            "自动生成章节节点：选择一级目录、二级、三级或全部层级，再点“从目录/标题重建章节节点”。它会替换既有章节节点、保留自由节点。",
            "阅读位置：读取你从阅读器带入的当前章节与内容块，在当前位置添加拆分点。",
            "关键词：为每个包含关键词的内容块添加拆分点；可选“在匹配位置之前”或“之后”。",
            "正则（多个）：每个匹配块添加拆分点，最多 300 个；支持多行正则表达式。",
            "页码：按约 600 字符/页估算，换算成字符偏移后吸附到内容块边界；页码从 1 开始。",
            "字符偏移：输入规范化纯文本中的字符偏移（从 0 开始），再吸附到内容块边界。",
            "段落序号：从 1 开始的正文段落块序号，映射到该段落边界。",
            "书签、批注：直接使用当前书中已有的书签或批注所在位置作为拆分点。",
            "手动选择段落：逐页浏览内容块，在每个条目点“前”或“后”添加拆分点。",
            "每 N 段规则、每 N 块分页规则：分别按正文段落块或全部内容块的间隔生成拆分点，输入不小于 1 的整数。",
        ]),
        h2("ch06-edit", "编辑节点"),
        p("点击节点列表中的条目会选中并载入编辑器。可以修改节点标题和备注，再点“保存修改”；“启用节点”开关切换后会立即保存并刷新上方列表的 ○/●、状态文字和“启用 N 个”计数，不必再点保存修改。其他按钮包括上移、下移、删除、与后一段合并、在阅读器中预览位置、禁用全部节点。合并会让后一个相邻区间并入当前节点，下一节点被禁用；禁用全部节点相当于取消本次拆分，再次启用节点即可恢复。"),
        p("列表和报告会显示来源、单元序号、字符起止偏移与上下文摘录；没有启用节点时执行会明确警告并按规则处理空计划。"),
        h2("ch06-options", "拆分输出选项"),
        p("“拆分输出选项”里可以设置输出编码、源编码、输出 BOM、换行（LF/CRLF）、不可编码策略、不可编码字符处理、包含元数据、包含目录、包含注释、注释括号样式、章节分隔符、拆分模式、是否保留章节标题、文件命名模板、文件名冲突处理等。这些选项与转换共用语义，但单独为拆分保存。"),
        bullets([
            "拆分模式：仅章节节点、仅自由节点、混合节点。执行时忽略模式之外的节点。",
            "拆分文件开头保留章节标题：关闭时会移除标题块，仅移除标题、不重排正文。",
            "命名模板：支持 {title} 书名、{author} 作者、{index} 序号、{node} 节点标题、{date} 日期；默认 {title}_{index}_{node}，最终会补 .txt 并清理不合法的文件名字符。",
            "文件名冲突处理：自动追加序号、覆盖同名文件、跳过同名文件。",
            "注释、编码、BOM、换行、不可编码处理、图片标记等与转 TXT 的相应选项含义一致；关闭注释与“包含注释”规则一致。",
        ]),
        h2("ch06-output", "预览、执行与报告"),
        p("点“预览拆分”会先检查：计划会生成多少个 TXT、每个文件名、起止偏移、内容块数、空区间、上下文摘要与警告。确认后才真正执行。执行是异步的，可取消；输出落在应用沙箱 filesDir/split/<bookId>/<时间戳>/ 下，每个输出可在报告中点击“保存到文件”另存。报告列出成功、失败、跳过、空区间、注释定位失败数、替换/跳过字符数和每个文件的大小、偏移等。"),
        p("没有启用节点、区间为空或所选书籍没有内容块时会给出明确警告或跳过报告；不会生成空白无提示的文件。"),
    ])


def ch07() -> str:
    return "\n".join([
        '<h1 id="ch07">格式支持、数据管理与限制</h1>',
        h2("ch07-formats", "支持格式"),
        bullets([
            "核心阅读：EPUB2、EPUB3、TXT、HTML、Markdown、FB2、FBZ、CBZ（图片漫画）。",
            "基础/尽力：MOBI、AZW3/KF8（非 DRM、PalmDOC）、RTF、DOCX、ODT；复杂版式、嵌套表格、审阅批注等不保证完整还原。",
            "明确不支持：PDF（未集成 PDF Kit，提示“PDF 未实现/需系统能力”）、CBR、DJVU；加密/DRM 文件会明确拒绝或提示。",
            "CBZ 只有图片：可以阅读、看目录/页码、全屏查看，但不支持转 TXT 或拆分文本。",
        ]),
        h2("ch07-data", "本地数据与缓存"),
        p("书籍副本保存在 filesDir/books/<bookId>/，解析缓存与图片在 cacheDir/books/<bookId>/。清理解析缓存不会删除书籍、进度、设置、书签、批注和封面；下次打开时会重新解析。删除书籍会移除对应副本、附属图片、缓存和该书的批注、书签等记录。"),
        p("设置页可以导出/导入 JSON 备份，批注面板也可以导出导入。备份不包含原书文件；内容哈希决定 bookId，相同文件重新导入后可恢复用户数据。"),
        h2("ch07-limits", "已知限制"),
        p("应用不申请网络权限，不加载远程图片，也不执行 EPUB/HTML 中的脚本。SVG 等矢量图的显示取决于系统能力。图片长按已可保存到相册与通过系统分享面板分享；系统 OCR 与 TTS 朗读仍未接入并给出明确提示。"),
        p("阅读分页是按实际视口和字体参数估算的，不是逐字形排版引擎；超长内容会按片段跨页续排。含 ruby 的段落使用专用排版，暂不支持选区批注。图片边框裁剪与空行清理预览确认在本版本尚未全部接入或需后续完善。"),
        p("本手册介绍的是 v1.4.1 的功能与限制。若界面文字与本书个别描述有出入，以应用当前版本的实际界面和提示为准。"),
    ])


def ch08_folders() -> str:
    return "\n".join([
        '<h1 id="ch08">文件夹分组与导出书本</h1>',
        p("v1.2.0 新增书架文件夹与导出书本功能。本章从新建文件夹、添加书本、批量移动讲到把原书导出到设备。"),
        h2("ch08-folders", "新建、浏览与管理文件夹"),
        p("书架顶部的筛选行始终有“全部”“未分类”“＋新建文件夹”和“管理”，后面跟随你已建立的每个文件夹。点文件夹名即可只看其中的书；点“未分类”只看没有放进任何文件夹的书。筛选会被记住，下次打开仍停在上次选的文件夹。"),
        p("新建文件夹：点筛选行的“＋新建文件夹”，输入名称后点“创建”。也可以进入“管理”，再点“＋新建文件夹”。名称会去掉首尾空格、把连续空白合并为一个空格，最长 36 个字符；同名文件夹（不区分大小写）会被拒绝，并显示原因。空文件夹也会保留，不会因为暂时没有书而消失。"),
        p("管理文件夹：点筛选行的“管理”。每个文件夹右侧显示当前书本数，配有“重命名”“删除”按钮。重命名会同时更新其中所有书的文件夹和当前筛选；删除文件夹只删除分类，把其中的书放回“未分类”，不会删除书本原文件、进度、批注或书签。删除书籍也不会自动删除文件夹。"),
        h2("ch08-add", "把书本放进文件夹"),
        p("单本加入：长按书封面（或列表卡片）打开“书籍详情”，在“文件夹”区域点选目标文件夹，或点“未分类”；然后点“保存文件夹与标签”。也可以直接在输入框里键入一个新文件夹名称再保存，新名称会自动建立文件夹。保存后该书在书架卡片、列表和筛选中都会显示新分类。"),
        p("批量移动：点右上角“多选”，勾选一本或多本；底部操作栏点“移动到文件夹”。在弹层中点某个文件夹右侧的“移入”，所有选中的书会一次移入；也可以点“移到未分类”。下方输入新名称并点“新建文件夹并移动”，会先建立文件夹再移动全部选中书本。完成后提示实际改动的本数并退出选择状态。"),
        p("说明：一本书同一时间只属于一个文件夹；只改变分类，不会移动或复制书籍文件。旧版本保存的分组名称会自动成为文件夹，旧数据无需手动迁移。文件夹名称和书本归属一并保存在本地数据中；JSON 备份也包含文件夹列表与所选书籍的归属。"),
        h2("ch08-export", "导出书本到设备"),
        p("单本导出：长按书本进入“书籍详情”，点“导出书本”。系统会打开文件保存选择器；选择设备上的位置并确认后，应用把沙箱里的原书文件按字节写出。建议文件名是“书名.原扩展名”（例如 食用指北.epub），你可以在系统界面中改名。取消选择器不会写入文件，也不会报错。"),
        p("批量导出：点“多选”，勾选若干书，底部点“导出”。应用会按选择顺序逐本打开系统保存界面；每本确认后继续下一本，进度层显示“正在导出第 i/N 本：书名”。中途取消会停止剩余导出并提示已成功导出多少本；遇到失败会在结束时列出。"),
        p("导出的内容是原始书籍文件，不包含阅读进度、书签、批注或设置；这些用户数据请使用设置页或批注面板的“导出 JSON 备份”。如果你需要的是重新排版的纯文本，请使用“转 TXT”或“按节点拆分”，而不是“导出书本”。"),
        bullets([
            "可导出书架上的任意可用原始格式（EPUB、TXT、HTML、Markdown、FB2、DOCX 等）；CBZ 等图片书也可导出原文件，但导出后的 TXT/拆分仍受原本格式支持范围限制。",
            "导出不改动书籍记录、分类、阅读进度或原书文件；同一本书可以多次导出到不同位置。",
            "如果原书副本缺失（例如被外部工具删除），会明确提示“找不到原书文件，无法导出”。",
            "批量导出每本书都会调用一次系统保存选择器，需要分别确认保存位置；取消一次后不会继续询问剩余书。",
        ]),
    ])


def ch09() -> str:
    return "\n".join([
        '<h1 id="ch09">更新日志</h1>',
        p("以下按时间倒序列出公开版本的主要更新。"),
        h2("log-1-4-1", "v1.4.1 — 2027-01-02（当前版本）"),
        p("行间图片与注标：EPUB/HTML 段落内图片按原顺序保留在文字流中，不再全部移到段末；读取有限 CSS 的字号相对尺寸和垂直对齐，按比例适配；段间大图继续独立显示并提高可用高度。图片式脚注图标保持行内，文字注标显示为红色圆角徽章，注释正文保留列表项；注释卡片在图标附近展开。"),
        p("手势与动画：左右区域点击分别上一页/下一页，中间点击显隐菜单；水平滑动不再限制起手 3/8 区域，支持方向锁定、触摸位移过滤、快速轻扫和边缘保护；修复拖动选择柄时清空选区的问题。默认翻页改为 200ms 整页平移，旧版默认无动画设置一次性迁移。"),
        p("测试与手册：新增手势路径、行内图片、图片尺寸和 EPUB 图片式脚注回归；全部自动化测试通过并完成 HarmonyOS 构建与 HAP 结构校验。内置《食用指北》同步更新到 1.4.1，并加入行内图片示例、手势自测方法与本章更新日志。"),
        h2("log-1-4-0", "v1.4.0 — 2026-12-25"),
        p("阅读进度按全书可读字数实时保存并防抖刷新：旋转/分屏/改版式后按同一字符位置恢复；分页改为按字符片段跨页续排，长段落不再独占一整页。阅读时间只累计前台、页面可见且非空闲的时间，按天按书保存。"),
        p("新增左右滑动翻页与灵敏度设置、单击阅读区中央隐藏/显示工具栏；图片按真实宽高布局，小图按阈值缩小显示，大图等比适配；设置面板新增对应开关与空闲阈值。"),
        p("新增 Canvas 阅读统计图表页（日字数/日时长、堆叠柱状/折线、直线/平滑、图例筛选、7/30/全部/自定义）与 CSV/JSON 导出。新增离线 BGM 面板（导入、多首、播放控制、循环、音量、淡入淡出、后台暂停策略）。TXT 转换与拆分输出新增空行清理选项。版本与内置《食用指北》同步升级至 1.4.0。"),
        h2("log-1-3-0", "v1.3.0 — 2026-12-20"),
        p("图片操作菜单接入两项系统能力：保存到相册（使用系统确认对话框，无需额外权限；确认后写入系统相册，取消有明确提示，不支持的格式建议改用保存到文件）和分享图片（Share Kit 系统分享面板，按图片扩展名选择 UTD 类型）。《食用指北》版本同步为 1.3.0，更新图片章节并移除相册/分享的不可用说明；系统 OCR 与 TTS 仍保持不可用。"),
        h2("log-1-2-0", "v1.2.0 — 2026-12-20"),
        p("新增文件夹分组：可新建、重命名、删除文件夹，按文件夹或未分类筛选，单本在书籍详情加入文件夹，多选批量移动到文件夹、移到未分类或新建并移动；空文件夹持久保留，删除文件夹只把书移到未分类。新增导出书本：书籍详情可单本导出，多选可批量导出原始书本到系统保存位置。内置《食用指北》更新到 1.2.0，新增“文件夹分组与导出书本”一章并补充批注颜色和 v1.1.1 更新日志；旧安装会原地刷新内置手册，保留你的批注/书签/进度。"),
        h2("log-1-1-1", "v1.1.1 — 2026-12-20"),
        p("修复弹注弹层点“下一条/上一条”时只有序号变化、标题和正文不更新的问题；批注新增玫红、杏橙、明黄、草绿、湖蓝、淡紫六种颜色，新建批注时可选色，批注卡片点色点可随时改色，颜色随备份保存。"),
        h2("log-1-1-0", "v1.1.0 — 2026-12-20"),
        p("版本号升至 1.1.0（versionCode 1000100）。首次启动和从旧版本升级后，默认书架会自动补入内置的使用手册《食用指北》；手册本身是 EPUB，含 3 条可点击弹注、ruby 注音示例、3 条预置批注、2 个预置书签和一张图片长按演示。"),
        h2("log-1-0-7", "v1.0.7 — 2026-12-19"),
        p("修复拆分节点编辑区“启用节点”开关只改临时值、需要再点保存修改才生效的问题：现在切换开关立即保存、刷新列表与启用计数并持久化；调整“主题与背景”按钮换行后的行间距。"),
        h2("log-1-0-6", "v1.0.6 — 2026-12-19"),
        p("修复转换中心、拆分页和设置页选项点击后选中态/按钮文字不随状态更新的问题；修复选项按钮横向出界，全部改为自动换行；TXT 转换加入 ruby 注音的全角括号输出。"),
        h2("log-1-0-5", "v1.0.5 — 2026-12-19"),
        p("修复图片长按被系统拖拽手势抢占的问题，长按菜单动作改为显式分发并支持滚动，添加说明文字点击入口；保存到文件、查看大图、复制信息接通并回归测试。"),
        h2("log-1-0-4", "v1.0.4 — 2026-12-19"),
        p("修复 ArkUI 分支按值传参导致翻页后正文不更新（退出重进才生效）的问题；新增 ruby 注音解析和上方小字渲染。"),
        h2("log-1-0-3", "v1.0.3 — 2026-12-19"),
        p("翻页改为同步提交，移除 turning 门控与动画/定时器依赖，新增 visibleBlocks 与 pageRenderKey。"),
        h2("log-1-0-2", "v1.0.2 — 2026-12-19"),
        p("修复阅读页短页默认垂直居中造成的留白、翻页未重置滚动偏移、分页高度估算过小；底部工具按钮改为自动换行。"),
        h2("log-1-0-1", "v1.0.1 — 2026-12-19"),
        p("修复导入出现 No such file or directory 的目录判断问题；为 ZIP 解压创建临时 .zip 文件名副本。"),
        h2("log-1-0-0", "v1.0.0 — 2026-12-19"),
        p("首个公开版本：本地书架与多格式解析、分页阅读、目录/书签/批注/全文搜索、弹注、图片长按、转 TXT、按节点拆分、阅读统计与本地数据备份。"),
    ])


CHAPTERS = [
    ("ch01", "开始之前", ch01()),
    ("ch02", "阅读与导航", ch02()),
    ("ch03", "注音、弹注与批注", ch03()),
    ("ch04", "图片、长按与查看", ch04()),
    ("ch05", "转 TXT 与选项说明", ch05()),
    ("ch06", "按节点拆分与选项说明", ch06()),
    ("ch07", "格式支持、数据管理与限制", ch07()),
    ("ch08", "文件夹分组与导出书本", ch08_folders()),
    ("ch09", "更新日志", ch09()),
]

CSS = """
body { font-family: serif; line-height: 1.75; margin: 5%; }
h1 { font-size: 1.8em; color: #3A2B27; margin-bottom: 0.8em; }
h2 { font-size: 1.25em; color: #7B4E52; margin-top: 1.6em; }
p { margin: 0.7em 0; }
ul { margin: 0.5em 0 1em; padding-left: 1.5em; }
li { margin: 0.35em 0; }
pre { white-space: pre-wrap; word-wrap: break-word; background: #F4EAE3; padding: 0.8em; border-radius: 8px; font-size: 0.85em; }
.center { text-align: center; }
img { max-width: 100%; height: auto; }
aside { border-top: 1px solid #D7BAB4; margin-top: 0.6em; padding-top: 0.5em; }
ruby { ruby-position: over; }
""".strip()


def xhtml(title: str, body: str) -> str:
    return ("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
            "<!DOCTYPE html>\n"
            "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\" "
            "lang=\"zh-CN\" xml:lang=\"zh-CN\">\n"
            "<head><title>" + esc(title) + "</title>"
            "<link rel=\"stylesheet\" type=\"text/css\" href=\"../styles/book.css\"/></head>\n"
            "<body>\n" + body + "\n</body></html>\n")


def nav_xhtml() -> str:
    items = []
    for i, (cid, title, body) in enumerate(CHAPTERS, start=1):
        subs = re.findall(r'<h2[^>]*id="([^"]+)"[^>]*>(.*?)</h2>', body)
        sub_html = ""
        if subs:
            sub_html = "<ol>" + "".join(
                f'<li><a href="text/{cid}.xhtml#{anchor}">{esc(re.sub(r"<[^>]+>", "", label))}</a></li>'
                for anchor, label in subs
            ) + "</ol>"
        items.append(f'<li><a href="text/{cid}.xhtml">{esc(title)}</a>{sub_html}</li>')
    return ("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<!DOCTYPE html>\n"
            "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\" "
            "lang=\"zh-CN\" xml:lang=\"zh-CN\">\n<head><title>目录</title></head>\n<body>\n"
            "<nav epub:type=\"toc\" id=\"toc\"><h1>食用指北 · 目录</h1><ol>" + "".join(items) + "</ol></nav>\n"
            "</body></html>\n")


def ncx_xml() -> str:
    points = []
    order = 1
    for cid, title, _ in CHAPTERS:
        points.append(f'<navPoint id="nav-{cid}" playOrder="{order}"><navLabel><text>{esc(title)}</text></navLabel>'
                      f'<content src="text/{cid}.xhtml"/></navPoint>')
        order += 1
    return ("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
            "<ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\" version=\"2005-1\">"
            "<head><meta name=\"dtb:uid\" content=\"urn:uuid:5b2c72d4-7e54-4bd2-9e6e-shizhi-zhibei-v110\"/>"
            "<meta name=\"dtb:depth\" content=\"1\"/><meta name=\"dtb:totalPageCount\" content=\"0\"/>"
            "<meta name=\"dtb:maxPageNumber\" content=\"0\"/></head>"
            "<docTitle><text>食用指北</text></docTitle><docAuthor><text>みゃー姉电子书阅读器项目</text></docAuthor>"
            "<navMap>" + "".join(points) + "</navMap></ncx>\n")


def content_opf() -> str:
    manifest = [
        '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
        '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>',
        '<item id="css" href="styles/book.css" media-type="text/css"/>',
        '<item id="cover" href="text/cover.xhtml" media-type="application/xhtml+xml"/>',
        '<item id="cover-image" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>',
        '<item id="icon-demo" href="images/icon-demo.png" media-type="image/png"/>',
    ]
    spine = ['<itemref idref="cover"/>']
    for cid, _, _ in CHAPTERS:
        manifest.append(f'<item id="{cid}" href="text/{cid}.xhtml" media-type="application/xhtml+xml"/>')
        spine.append(f'<itemref idref="{cid}"/>')
    return ("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
            "<package xmlns=\"http://www.idpf.org/2007/opf\" unique-identifier=\"pub-id\" version=\"3.0\">\n"
            "<metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\">\n"
            "<dc:identifier id=\"pub-id\">urn:uuid:5b2c72d4-7e54-4bd2-9e6e-5f09a5a1b110</dc:identifier>\n"
            "<dc:title>食用指北</dc:title>\n"
            "<dc:creator>みゃー姉电子书阅读器项目</dc:creator>\n"
            "<dc:language>zh-CN</dc:language>\n"
            "<dc:description>みゃー姉电子书阅读器 v1.4.1 内置使用手册：行间图片、注标与手势、转换与拆分选项说明、文件夹与导出、图片相册与分享、更新日志。</dc:description>\n"
            "<dc:publisher>みゃー姉</dc:publisher>\n"
            "<meta property=\"dcterms:modified\">2027-01-02T10:00:00Z</meta>\n"
            "<meta name=\"cover\" content=\"cover-image\"/>\n"
            "</metadata>\n<manifest>\n" + "\n".join(manifest) + "\n</manifest>\n"
            "<spine toc=\"ncx\">\n" + "\n".join(spine) + "\n</spine>\n</package>\n")


def main() -> None:
    RAW_OUT.parent.mkdir(parents=True, exist_ok=True)
    cover = make_cover()
    icon_demo = make_icon_demo()
    files: list[tuple[str, bytes]] = [
        ("META-INF/container.xml", b"<?xml version=\"1.0\" encoding=\"utf-8\"?><container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"OEBPS/content.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>"),
        ("OEBPS/content.opf", content_opf().encode("utf-8")),
        ("OEBPS/nav.xhtml", nav_xhtml().encode("utf-8")),
        ("OEBPS/toc.ncx", ncx_xml().encode("utf-8")),
        ("OEBPS/styles/book.css", CSS.encode("utf-8")),
        ("OEBPS/images/cover.jpg", cover),
        ("OEBPS/images/icon-demo.png", icon_demo),
        ("OEBPS/text/cover.xhtml", COVER.encode("utf-8")),
    ]
    for cid, _, body in CHAPTERS:
        files.append((f"OEBPS/text/{cid}.xhtml", xhtml(f"食用指北 · {cid}", body).encode("utf-8")))
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        info = zipfile.ZipInfo("mimetype", ZIP_DATE)
        info.compress_type = zipfile.ZIP_STORED
        z.writestr(info, b"application/epub+zip")
        for name, data in files:
            info = zipfile.ZipInfo(name, ZIP_DATE)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, data)
    data = out.getvalue()
    RAW_OUT.write_bytes(data)
    report = {
        "output": str(RAW_OUT),
        "size": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
        "entry_count": len(files) + 1,
        "chapters": [{"id": cid, "title": title} for cid, title, _ in CHAPTERS],
        "cover_jpeg_size": len(cover),
        "icon_demo_png_size": len(icon_demo),
        "manual_version": "1.4.1",
        "generated_by": "tools/make_manual_epub.py",
    }
    REPORT_OUT.parent.mkdir(parents=True, exist_ok=True)
    REPORT_OUT.write_text(__import__("json").dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"wrote {RAW_OUT} size={len(data)} sha256={report['sha256']} chapters={len(CHAPTERS)} entries={report['entry_count']}")


if __name__ == "__main__":
    main()
