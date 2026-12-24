# hermes-icon-switcher

Đổi icon của app [Hermes Agent](https://github.com/NousResearch/hermes-agent) trên Windows, ngay trong Hermes. Bấm một icon là taskbar đổi theo, không cần khởi động lại.

![Trang chọn icon](preview.png)

## Cài nhanh: nhờ agent

Gửi câu này cho Hermes:

> Cài https://github.com/RectorPh/hermes-icon-switcher theo mục "Cho agent" trong README. Trả lời mình bằng tiếng Việt.

## Cách dùng

1. Trong Hermes, bấm **Ctrl+K**, gõ `icon`, chọn **Đổi icon Hermes…**
2. Bấm một trong 70 icon, hoặc **Chọn ảnh từ máy…** để dùng ảnh của bạn.
3. Muốn quay lại thì bấm **Về icon gốc**.

Icon đã chọn được giữ sau khi tắt mở Hermes, sau khi Hermes cập nhật và sau khi khởi động lại máy.

## Đổi được ở đâu

| Chỗ | Đổi được không |
|---|---|
| Taskbar, khi Hermes đang mở | Có |
| Shortcut **Hermes** ngoài Desktop | Có. Bộ cài tạo shortcut nếu máy chưa có. |
| Start menu | Không. Icon này nằm trong gói cài có chữ ký số của Hermes. |
| Hermes đã ghim (pin) vào taskbar | Không. Ô đã ghim giữ icon gốc và cửa sổ đang mở hiện thành một ô riêng, nên hãy bỏ ghim rồi mở Hermes bằng shortcut ngoài Desktop. |

Gói này chỉ dành cho Windows. Nó được test tự động với Hermes 1.1.0 trên Windows Server 2025, cùng nhân với Windows 11 24H2. Windows 10 chưa thử.

## Cho agent

Chạy bằng PowerShell trên Windows, không cần quyền Admin.

1. Kiểm tra Hermes đã cài và đã mở ít nhất một lần: `Test-Path "$env:LOCALAPPDATA\hermes"` phải là `True`. Nếu không, dừng lại và báo người dùng.
2. Tải và cài:

```powershell
$ProgressPreference = 'SilentlyContinue'
Invoke-WebRequest -UseBasicParsing https://github.com/RectorPh/hermes-icon-switcher/archive/refs/heads/main.zip -OutFile "$env:TEMP\hermes-icon-switcher.zip"
Expand-Archive "$env:TEMP\hermes-icon-switcher.zip" $env:USERPROFILE -Force
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\hermes-icon-switcher-main\install.ps1"
```

   Muốn bắt đầu bằng icon khác thì thêm `-Icon <tên>` (xem tên bằng `-List`). Không muốn có shortcut ngoài Desktop thì thêm `-NoShortcut`.
3. Kiểm tra: output phải có `watcher running, icon: custom ...`, và `Get-Content "$env:LOCALAPPDATA\HermesIconSwitcher\state.json"` phải có `"mode": "custom"`.
4. Nhờ người dùng nhìn taskbar, rồi chỉ họ mở trang chọn icon bằng Ctrl+K → `icon`. Không thấy lệnh thì bấm Ctrl+K → **Reload desktop plugins**.

Có lỗi thì đọc `%LOCALAPPDATA%\HermesIconSwitcher\watcher.log`.

## Gỡ

Chạy `install.ps1 -Uninstall`. Hermes có lại icon gốc ngay, và mọi file của gói này bị xoá, kể cả ảnh bạn đã thêm.

## Cách hoạt động

Gói có hai phần, nói chuyện với nhau qua thư mục dữ liệu riêng của plugin:

- **`icon-switcher`**: plugin vẽ trang chọn icon trong Hermes.
- **`HermesIcon.ps1`**: tiến trình nền, tự chạy khi đăng nhập Windows. Nó không sửa file của Hermes mà gắn icon lên cửa sổ đang mở, kèm một mã nhận dạng riêng để taskbar dùng icon của cửa sổ thay vì icon trong gói cài. Khi chạy thử, nó tốn khoảng 1% của một nhân CPU và 125–150 MB RAM.

Code dùng giấy phép MIT. Ảnh icon không nằm trong repo này: bộ cài tải từ [hermes-god-icons](https://github.com/RectorPh/hermes-god-icons), xem [NOTICE](https://github.com/RectorPh/hermes-god-icons/blob/main/NOTICE.md) về bản quyền ảnh.
