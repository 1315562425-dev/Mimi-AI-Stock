"""统一深色专业金融终端样式表与颜色规范（绿色=上涨/盈利，红色=下跌/风险）。"""

DARK_QSS = """
QMainWindow, QWidget {
    background-color: #0b0f19;
    color: #e5e7eb;
    font-family: "Microsoft YaHei UI", "Segoe UI", sans-serif;
    font-size: 13px;
}
QListWidget#NavList {
    background-color: #111827;
    border: none;
    outline: none;
    padding-top: 6px;
}
QListWidget#NavList::item {
    padding: 11px 14px;
    color: #9ca3af;
    border-left: 3px solid transparent;
    border-radius: 4px;
    margin: 1px 6px;
}
QListWidget#NavList::item:hover {
    background-color: #1f2937;
    color: #f3f4f6;
}
QListWidget#NavList::item:selected {
    background-color: #1e293b;
    color: #60a5fa;
    border-left: 3px solid #3b82f6;
    font-weight: bold;
}
QFrame#Card {
    background-color: #111827;
    border: 1px solid #1f2937;
    border-radius: 8px;
}
QLabel#PageTitle {
    font-size: 17px;
    font-weight: bold;
    color: #f9fafb;
}
QLabel#Muted {
    color: #9ca3af;
    font-size: 12px;
}
QPushButton {
    background-color: #1f2937;
    color: #e5e7eb;
    border: 1px solid #374151;
    border-radius: 6px;
    padding: 6px 14px;
}
QPushButton:hover {
    background-color: #374151;
    border-color: #6b7280;
}
QPushButton#PrimaryBtn {
    background-color: #2563eb;
    border-color: #3b82f6;
    color: #ffffff;
    font-weight: bold;
}
QPushButton#PrimaryBtn:hover {
    background-color: #3b82f6;
}
QPushButton#DangerBtn {
    background-color: #475569;
    border-color: #64748b;
    color: #ffffff;
}
QPushButton#DangerBtn:hover {
    background-color: #64748b;
}
QPushButton#SuccessBtn {
    background-color: #0284c7;
    border-color: #0ea5e9;
    color: #ffffff;
    font-weight: bold;
}
QPushButton#SuccessBtn:hover {
    background-color: #0ea5e9;
}
QLineEdit, QComboBox, QSpinBox, QDoubleSpinBox, QTextEdit, QPlainTextEdit {
    background-color: #0b0f19;
    color: #e5e7eb;
    border: 1px solid #374151;
    border-radius: 5px;
    padding: 5px 8px;
}
QLineEdit:focus, QComboBox:focus, QTextEdit:focus, QPlainTextEdit:focus {
    border-color: #3b82f6;
}
QTableWidget {
    background-color: #0b0f19;
    alternate-background-color: #111827;
    gridline-color: #1f2937;
    border: 1px solid #1f2937;
    border-radius: 6px;
    selection-background-color: #1e3a5f;
}
QHeaderView::section {
    background-color: #111827;
    color: #9ca3af;
    border: none;
    border-bottom: 1px solid #1f2937;
    border-right: 1px solid #1f2937;
    padding: 6px 8px;
    font-weight: bold;
}
QTabWidget::pane {
    border: 1px solid #1f2937;
    border-radius: 6px;
    background-color: #0b0f19;
}
QTabBar::tab {
    background-color: #111827;
    color: #9ca3af;
    padding: 8px 16px;
    border: 1px solid #1f2937;
    border-bottom: none;
    border-top-left-radius: 5px;
    border-top-right-radius: 5px;
}
QTabBar::tab:selected {
    background-color: #0b0f19;
    color: #60a5fa;
    font-weight: bold;
}
QProgressBar {
    background-color: #111827;
    border: 1px solid #1f2937;
    border-radius: 4px;
    text-align: center;
    height: 16px;
}
QProgressBar::chunk {
    background-color: #2563eb;
    border-radius: 3px;
}
"""

COLOR_UP = "#ef4444"     # 红色：A股上涨、正收益、盈利、买入方向
COLOR_DOWN = "#22c55e"   # 绿色：A股下跌、负收益、亏损
COLOR_FLAT = "#9ca3af"   # 灰色：持平、无变化、暂无数据
COLOR_WARN = "#f59e0b"   # 橙黄色：警告、等待、注意风险
