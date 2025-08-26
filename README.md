# OKXWatcherApp

一个简单的 macOS 菜单栏 App（Swift + AppKit + SPM 可执行目标），用于展示 OKX 合约持仓盈亏与最新价格（当前为模拟数据占位）。

## 目标功能
- 菜单栏显示当前合计持仓盈亏 (Realized / Unrealized 可后续细分)
- 下拉菜单列出每个合约：合约ID / 当前价格 / PnL
- 手动刷新 & 定时刷新
- 后续：真实 OKX API 请求、API Key 管理与安全存储、签名、更多字段（持仓数量、杠杆、收益率等）

## 运行
```
swift build
swift run OKXWatcherApp
```

## 后续待办
- OKX REST API: /api/v5/account/positions 获取持仓 -> 解析 unrealizedPnl / upl 或 pnl 字段
- OKX 市价: /api/v5/market/tickers 或 /api/v5/market/index-tickers 过滤合约
- HMAC(SHA256) 签名 (OKX V5) + 头信息: OK-ACCESS-KEY, OK-ACCESS-SIGN, OK-ACCESS-TIMESTAMP, OK-ACCESS-PASSPHRASE
- 将密钥保存在 Keychain
- 增加用户配置（刷新频率、展示币种、盈亏计价币）
- 错误/限频处理与重试
- 单元测试：API 解析逻辑

## License
MIT
