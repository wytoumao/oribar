// Every Chinese word on the site. Apps, files and dates in `launcher` are made up.
const R = require('./release.js');
const { app, file, command, layout, site } = require('./samples.js')({
  path: '文件路径', version: '应用版本', created: '创建时间', opened: '上次打开时间', modified: '修改时间', keyword: '关键词', confirm: '执行前确认', yes: '是', no: '否', command: '系统命令',
});

module.exports = {
  lang: 'zh-Hans', path: '/', locale: 'zh_CN', pictures: 'zh',
  other: { lang: 'en', path: '/en/', name: 'English' },

  page: {
    title: 'Oribar 折羽：免费开源的 Mac 启动器',
    description: 'Oribar（折羽）是一个免费开源的 macOS 启动器：拼音搜索、剪贴板历史、截图标注、文字识别、翻译和本地加密保险库。',
    navLabel: '页面导航', navPinyin: '拼音搜索', navTools: '工具', navVault: '保险库', navNetwork: '联网说明', navInstall: '安装', get: '下载',

    heroHead: '<span>常用的 Mac 小工具，</span><span>折进一个 App</span>',
    heroText: `启动器、剪贴板历史、截图标注、文字识别、翻译、加密保险库。原生 Swift 写的，免费开源，安装包 ${R.size}。`,
    getVersion: `下载 ${R.version}`, copyLink: '复制网址，到 Mac 上打开', viewSource: '看源码',
    heroNote: '需要 Apple 芯片和 macOS 14 以上。第一次打开会被系统拦一下，<a href="#install">看看怎么放行</a>。',
    foldLabel: '一张写着「羽」字的米字格折成一只鸟。按一下展开，再按一下折回去。',

    tryHead: '这个启动器能直接打字',
    tryText: '装好以后，按 <kbd>⌥ 空格</kbd> 叫出来<span class="has-keys">，在这个页面上按也行</span>。应用和文件是示例，拼音规则和真的一样。',
    firstLabel: '先看哪类结果', firstApp: '应用', firstDoc: '文件', inputLabel: '在这里打字搜索', inputHint: '搜索应用、文件、命令，或直接输入算式', demoNote: '网页演示', resultsLabel: '搜索结果',

    pinyinHead: '<span>中文名字，</span><span>打拼音首字母就能找到</span>',
    pinyinText: '全拼、首字母、混着打都认。多音字也认：重庆打 <code>cq</code> 或 <code>zq</code>，银行打 <code>yh</code> 或 <code>yx</code>。<span class="nb">5 万个文件里搜</span> <code>wyy</code>，实测 21 毫秒<small>（M4 Mac mini，1.0.6）</small>。',
    pinyinKeys: '换一种打法',

    toolsHead: '按快捷键，直接打开',
    toolsText: '下面是默认的按法，都能在设置里改。',
    toolsMore: '还有录屏 <kbd>⇧⌥R</kbd>（存 MP4 或 GIF）、搜当前 App 的菜单 <kbd>⌥M</kbd>、拖拽暂存架 <kbd>⇧⌘D</kbd>。',

    vaultHead: '<span>密码和密钥，</span><span>锁在这台 Mac 上</span>',
    vaultText: '按 <kbd>⌥K</kbd> 打开。没有账号，也不同步。',
    vaultLockedAlt: '锁上的保险库：左边能看到条目名称，右边要求用 Touch ID 或主密码解锁。',
    vaultOpenAlt: '解锁后的保险库：账号、密码、网址和备注，密码显示为圆点，旁边有复制按钮。内容是示例。',
    vaultSwitch: '看保险库的哪一面', vaultLocked: '锁着的时候', vaultOpen: '解锁以后',

    networkHead: '什么时候会联网',
    networkText: '搜索、剪贴板、截图、文字识别、录屏、笔记、保险库都不联网。没有账号，没有统计，也不会自动检查更新。会往外发东西的只有这几样。',
    networkDo: '你在做什么', networkSent: '发出去的内容', networkTo: '发到哪里',

    installHead: '安装',
    installText: '需要 Apple 芯片的 Mac，macOS 14 或更新。Intel 的 Mac 暂时没有安装包。',
    getFile: `下载 ${R.file}`, buildText: '也可以自己编译：', copy: '复制',

    logHead: '最近更新', logAll: '全部更新记录',

    endHead: 'Oribar 免费，也开源', copyShort: '复制网址', licence: 'Oribar（折羽），用 GPL-3.0 开源',
    footSource: '源码', footIssues: '反馈问题', footSecurity: '安全说明',

    missTitle: '没有这个页面 - Oribar', missHead: '没有这个页面', missText: '网址可能打错了，或者页面已经搬走。', missLink: '回到首页',
  },

  chips: [['wyy', '拼音首字母'], ['128*6.5', '算账，带大写金额'], ['suoping', '系统命令'], ['zuobanping', '窗口靠左半屏'], ['xz', '下载 Oribar']],
  spellings: [
    ['wyy', '三个首字母，对上前三个字。'], ['wangyiyun', '全拼也行。'], ['yinyue', '从中间的字开始打也行。'],
    ['网易y', '汉字和拼音可以混着打。'], ['wyyyl', '「乐」念 yuè 也念 lè，两个音都认。'],
  ],
  vault: [
    ['本地加密', '用 AES-256-GCM 加密，主密码要过 60 万次 PBKDF2 运算。'],
    ['Touch ID 开锁', '每 14 天要重新输一次主密码。放着不用，15 分钟后自己锁上。'],
    ['复制完会清掉', '复制出来的密码不进 Oribar 的剪贴板历史，30 秒后从剪贴板清掉。'],
    ['主密码没法找回', '忘了就打不开，请记牢。换电脑时可以导出一份加密备份。'],
  ],
  network: {
    sent: '发出去', to: '发到',
    rows: [
      ['翻译、截图翻译', '要翻译的文字', '默认是 Google 翻译的公开接口。你另外开了别的翻译服务，也会同时发给它们'],
      ['AI 聊天', '你发的消息', '你填的服务商。没填 key 就用不了'],
      ['查 IP 归属地', '要查的 IP', 'ipwho.is'],
      ['网页搜索', '搜索词', '交给浏览器打开你选的搜索引擎'],
    ],
  },
  steps: [
    ['拖进「应用程序」', '打开下载好的 DMG，把 Oribar 拖进去。'],
    ['打开一次，再去放行', 'macOS 会拦下来，因为这个 App 还没有做 Apple 公证。去「系统设置 → 隐私与安全性」，在下面点「仍要打开」。'],
    ['给两个权限', '「辅助功能」用来往别的 App 里粘贴、摆窗口。「录屏」用来截图、识别文字和录屏。用到时系统会问你。'],
  ],
  log: [
    ['1.0.7', '2026-12-27', '2026 年 12 月 27 日', [
      '查 IP 归属地恢复正常。打 <code>ip</code> 加任意公网地址，再按 Tab 就能查。',
      '在启动器里按 Tab 或回车打开一个列表（比如 <code>kill</code> 的进程列表），可以接着打字筛选，不再掉回普通搜索。']],
    ['1.0.6', '2026-12-20', '2026 年 12 月 20 日', [
      '拖动启动器更跟手。在 60 Hz 的屏幕上，窗口落后鼠标的时间从 17 毫⁠秒降到 2.5 毫⁠秒（中位数）。拖窗口时屏幕中间不再冒出辅助线。',
      '安装包换了签名证书，从 1.0.4 或更早的版本升级，要重新给一次权限。']],
    ['1.0.5', '2026-12-19', '2026 年 12 月 19 日', ['没有粘贴权限时，双击剪贴板条目会说明原因并去申请，不再一声不吭。「登录时启动」真的生效了。']],
  ],

  tools: {
    clipboard: ['剪贴板历史', '', '复制过的文字、图片、文件、链接、颜色都在，⌘1 到 ⌘9 直接粘贴，默认留 60 天。顺序粘贴板能把几样东西依次贴出去，适合填表。', '剪贴板历史窗口，列出最近复制的九样东西，每行前面有数字。内容是示例。', '顺序粘贴板窗口，排着姓名、电话和地址三项。内容是示例。'],
    shot: ['截图标注', '', '箭头、序号、荧光笔、马赛克、文字都有。画完按回车就复制，也能钉在桌面上。', '在一张徒步路线图上标注：三个序号、一个箭头和「在这儿集合」，电话号码用圆点遮住了，下面是标注工具栏。'],
    cutout: ['抠图', '在截图工具栏里', '点一下，主体留下，背景变透明。用的是 macOS 自带的识别，不联网。', '抠图窗口：左半边是原图，右半边背景变成透明格子，只剩一只纸鸟。'],
    ocr: ['文字识别', '', '框住图片，字就能复制，二维码也认。在本机识别，不联网。', '文字识别窗口：左边是一张茶馆菜单的照片，右边是识别出来的文字。'],
    'shot-translate': ['截图翻译', '', '框住看不懂的地方，译文直接盖在原图上。', '截图翻译窗口：公园告示牌上的英文换成了中文「请不要投喂鸟类」。'],
    translate: ['翻译', '', '默认用 Google 翻译的公开接口。也能加上 DeepL、有道、腾讯、百度、彩云，填你自己的 key，几家的译文一起出。', '翻译窗口：上面是一句讲末班渡轮的英文，下面是中文译文。内容是示例。'],
    snippets: ['文本片段', '', '常用的话存下来，用关键词找。里面可以放日期、剪贴板内容和光标位置。', '文本片段窗口：一份会议纪要模板，右边的菜单能插入输入框、日期和剪贴板内容。'],
    notes: ['笔记', '', '随手记的 Markdown 小窗口，存在本机。', '笔记窗口：一份周六徒步的待办清单。内容是示例。'],
    chat: ['AI 聊天', '', '填你自己的 key 就能用，支持 DeepSeek、OpenAI 和兼容的接口。', 'AI 聊天窗口：请「正则生成器」写一个匹配日期的正则。内容是示例。'],
    layouts: ['窗口布局', '在启动器里搜 window', '33 种摆法，搜「左半屏」也能找到。点小格子看看效果。', '窗口摆法'],
  },
  layouts: ['左半屏', '右半屏', '上半屏', '下半屏', '左上角', '右上角', '左下角', '右下角', '左三分之一', '中三分之一', '右三分之一', '左三分之二', '右三分之二', '左四分之三', '右四分之三', '上四分之三', '下四分之三', '左五分之四', '右五分之四', '上五分之四', '下五分之四', '最大化', '几乎最大化', '居中', '上方居中', '左侧居中', '下方居中', '右侧居中', '放大', '缩小'],

  // Words page.js shows while the page is in use. {x} is filled in there.
  ui: {
    copied: '已复制', copyFailed: '没复制成，请手动选中',
    empty: '打几个字母试试，比如 wyy、cq、128*6.5。',
    put: '已拷贝 {x}', putFailed: '浏览器不让拷贝，装好以后可以',
    dark: '换成深色了，再按一次换回来', light: '换回浅色了',
    open: '网页里打不开「{x}」，装好以后按回车就行', run: '网页里动不了你的 Mac。装好以后按回车就会{x}', window: '网页里挪不了窗口，装好以后按回车就行', later: '「{x}」装好以后才能用',
    tour: ['128*6.5', 'suoping', 'zuobanping', 'wyy'],
  },

  launcher: {
    t: {
      groups: { app: '应用结果', doc: '文档结果', web: '默认搜索' },
      searchWith: '使用 {name} 搜索「{q}」', uppercase: '大写金额',
      actions: {
        app: [['open', 'open', '打开'], ['new', 'docplus', '新建文档'], ['finder', 'folder', '在访达中显示'], ['path', 'link', '拷贝路径'], ['info', 'info', '显示简介']],
        file: [['open', 'open', '打开'], ['copy', 'copy', '拷贝'], ['finder', 'folder', '在访达中显示'], ['path', 'link', '拷贝路径'], ['info', 'info', '显示简介']],
        command: [['run', 'play', '执行']],
        window: [['run', 'window', '应用布局']],
        calc: [['copy-result', 'copy', '拷贝结果'], ['copy-rmb', 'yen', '拷贝人民币大写'], ['copy-formula', 'equal', '拷贝算式']],
        web: [['go', 'open', '打开链接'], ['copy-url', 'copy', '拷贝链接']],
        site: [['go', 'open', '打开']],
      },
    },
    web: [
      { name: 'Google', url: 'https://www.google.com/search?q=' },
      { name: 'Baidu', url: 'https://www.baidu.com/s?wd=' },
      { name: 'Bing', url: 'https://www.bing.com/search?q=' },
    ],
    items: [
      app('网易云音乐', 'wang yi yun yin yue/le', '网', 'red', 'NeteaseMusic', '音乐 · 218.4 MB', ['3.0.8', '2026/08/18 15:57', '2026/12/24 21:16']),
      app('微信', 'wei xin', '微', 'green', 'WeChat', '社交 · 612 MB', ['4.1.2', '2026/09/02 10:20', '2026/12/25 09:41']),
      app('备忘录', 'bei wang lu', '备', 'amber', 'Notes', '效率 · 41 MB', ['4.13', '2026/09/15 08:00', '2026/12/25 08:12']),
      app('日历', 'ri li', '日', 'red', 'Calendar', '效率 · 36 MB', ['16.0', '2026/09/15 08:00', '2026/12/25 08:30']),
      app('照片', 'zhao pian', '照', 'amber', 'Photos', '摄影 · 58 MB', ['11.0', '2026/09/15 08:00', '2026/12/20 19:03']),
      app('地图', 'di tu', '地', 'green', 'Maps', '导航 · 63 MB', ['4.0', '2026/09/15 08:00', '2026/12/23 18:45']),
      app('系统设置', 'xi tong she zhi', '设', 'ink', 'System Settings', '工具 · 12 MB', ['15.0', '2026/09/15 08:00', '2026/12/22 14:09']),
      app('终端', 'zhong duan', '终', 'ink', 'Terminal', '工具 · 11 MB', ['2.15', '2026/09/15 08:00', '2026/12/25 10:02']),
      app('腾讯会议', 'teng xun hui yi', '会', 'sky', 'TencentMeeting', '商务 · 540 MB', ['3.30', '2026/10/11 09:30', '2026/12/24 15:00']),
      app('支付宝', 'zhi fu bao', '支', 'sky', 'Alipay', '财务 · 96 MB', ['10.7', '2026/10/08 12:00', '2026/12/21 20:18']),
      app('Safari 浏览器', 'liu lan qi', 'S', 'sky', 'Safari', '工具 · 16 MB', ['20.1', '2026/09/15 08:00', '2026/12/25 10:31'], { keys: ['safari'] }),
      app('音乐', 'yin yue/le', '音', 'red', 'Music', '音乐 · 84 MB', ['1.6', '2026/09/15 08:00', '2026/11/30 22:10']),
      app('Xcode', '', 'X', 'sky', 'Xcode', '开发 · 3.4 GB', ['27.2', '2026/12/02 11:11', '2026/12/25 09:58']),
      app('Visual Studio Code', '', 'V', 'sky', 'Visual Studio Code', '开发 · 410 MB', ['1.108', '2026/10/03 17:22', '2026/12/25 10:05'], { keys: ['vsc'] }),

      file('五一游玩计划.md', 'wu yi you wan ji hua', '五', 'sky', '~/Documents/出行', 'Markdown 文稿 · 4 KB', '2026/12/18 22:40'),
      file('物业押金收据.pdf', 'wu ye ya jin shou ju', '物', 'red', '~/Documents/票据', 'PDF 文稿 · 312 KB', '2026/11/06 09:12'),
      file('重庆行程.pages', 'chong/zhong qing xing/hang cheng', '重', 'amber', '~/Documents/出行', 'Pages 文稿 · 1.2 MB', '2026/12/11 20:05'),
      file('徒步路线.png', 'tu bu lu xian', '徒', 'green', '~/Desktop', 'PNG 图像 · 880 KB', '2026/12/25 10:12', { image: 'map' }),
      file('徒步清单.pdf', 'tu bu qing dan', '徒', 'red', '~/Desktop', 'PDF 文稿 · 96 KB', '2026/12/25 10:20'),
      file('会议纪要 12-18.md', 'hui/kuai yi ji yao', '会', 'sky', '~/Documents/工作', 'Markdown 文稿 · 7 KB', '2026/12/18 17:30'),
      file('报价单 终稿.numbers', 'bao jia dan zhong gao', '报', 'green', '~/Documents/工作', 'Numbers 表格 · 640 KB', '2026/12/24 18:52'),
      file('银行流水 11 月.pdf', 'yin hang/xing liu shui yue', '银', 'red', '~/Documents/票据', 'PDF 文稿 · 208 KB', '2026/12/01 08:20'),
      file('锁屏壁纸.png', 'suo ping bi zhi', '锁', 'teal', '~/Pictures', 'PNG 图像 · 5.1 MB', '2026/10/30 23:11'),
      file('新房装修待问.md', 'xin fang zhuang xiu dai wen', '新', 'sky', '~/Documents', 'Markdown 文稿 · 3 KB', '2026/12/09 21:47'),

      command('Lock Screen', '锁屏', 'suo ping', 'lockscreen', 'lock', true),
      command('Switch Dark Mode', '切换深色模式', 'qie huan shen se mo shi', 'switchdarkmode', 'half', false),
      command('Empty Trash', '清空废纸篓', 'qing kong fei zhi lou', 'emptytrash', 'trash', true),
      command('Screen Saver', '启动屏幕保护程序', 'qi dong ping mu bao hu cheng xu', 'screensaver', 'display', false),
      command('Restart', '重启电脑', 'chong/zhong qi dian nao', 'restart', 'restart', true),
      command('Clean Screen & Keyboard', '清洁屏幕与键盘', 'qing jie ping mu yu jian pan', 'cleanscreen', 'keyboard', false),
      command('Toggle Volume Mute', '静音/取消静音', 'jing yin qu xiao jing yin', 'mute', 'mute', false),

      layout('Left Half', 'left-half', [0, 0, 0.5, 1], ['左半屏', 'zuobanping', 'left', 'window', 'chuangkou']),
      layout('Right Half', 'right-half', [0.5, 0, 0.5, 1], ['右半屏', 'youbanping', 'right', 'window', 'chuangkou']),
      layout('Top Left', 'top-left', [0, 0, 0.5, 0.5], ['左上角', 'zuoshangjiao', 'window', 'chuangkou']),
      layout('First Two Thirds', 'first-two-thirds', [0, 0, 0.6667, 1], ['左三分之二', 'window', 'chuangkou']),
      layout('Maximize', 'maximize', [0, 0, 1, 1], ['最大化', 'zuidahua', 'max', 'window', 'chuangkou']),
      layout('Center', 'center', [0.2, 0.18, 0.6, 0.64], ['居中', 'juzhong', 'window', 'chuangkou']),

      site('download', `下载 Oribar ${R.version}`, 'xia zai', ['download'], `${R.file} · ${R.size}`, '需要 Apple 芯片，macOS 14 以上', R.dmg),
      site('install', '安装说明', 'an zhuang shuo ming', ['install'], '在这个页面上', '第一次打开要多点一步', '#install'),
      site('network', '什么时候会联网', 'shen me shi hou hui lian wang', ['privacy'], '在这个页面上', '一张表说清楚', '#network'),
      site('source', 'Oribar 源码', 'yuan ma', ['github'], 'github.com/wytoumao/oribar', 'GPL-3.0 开源', R.repo),
    ],
  },
};
