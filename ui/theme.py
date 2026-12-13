"""统一深色专业金融终端样式表与颜色规范（A股：红色=上涨/盈利，绿色=下跌/亏损）。"""

DARK_QSS = """
QMainWindow, QWidget {
    background-color: #0b0f19;
    color: #e2e8f0;
    font-family: "Microsoft YaHei UI", "Segoe UI", sans-serif;
    font-size: 13px;
}
QScrollArea {
    background-color: transparent;
    border: none;
}
QFrame#Sidebar {
    background-color: #0f1624;
    border-right: 1px solid #1e293b;
}
QFrame#TopBar {
    background-color: #0f1624;
    border-bottom: 1px solid #1e293b;
}
QListWidget#NavList {
    background-color: transparent;
    border: none;
    outline: none;
    padding: 6px 0px;
}
QListWidget#NavList::item {
    padding: 10px 14px;
    color: #94a3b8;
    border-left: 3px solid transparent;
    border-radius: 6px;
    margin: 2px 8px;
}
QListWidget#NavList::item:hover {
    background-color: #172033;
    color: #f1f5f9;
}
QListWidget#NavList::item:selected {
    background-color: #1e293b;
    color: #f8fafc;
    border-left: 3px solid #3b82f6;
    font-weight: bold;
}
QFrame#Card {
    background-color: #111827;
    border: 1px solid #1e293b;
    border-radius: 8px;
}
QFrame#CardElevated {
    background-color: #161f30;
    border: 1px solid #263349;
    border-radius: 8px;
}
QLabel {
    background-color: transparent;
}
QLabel#PageTitle {
    font-size: 16px;
    font-weight: bold;
    color: #f8fafc;
}
QLabel#SectionTitle {
    font-size: 13px;
    font-weight: bold;
    color: #cbd5e1;
}
QLabel#Muted {
    color: #94a3b8;
    font-size: 12px;
}
QPushButton {
    background-color: #1e293b;
    color: #e2e8f0;
    border: 1px solid #334155;
    border-radius: 6px;
    padding: 6px 12px;
}
QPushButton:hover {
    background-color: #293548;
    border-color: #475569;
}
QPushButton:pressed {
    background-color: #0f172a;
}
QPushButton:disabled {
    background-color: #111827;
    color: #64748b;
    border-color: #1e293b;
}
QPushButton#PrimaryBtn {
    background-color: #2563eb;
    border: 1px solid #3b82f6;
    color: #ffffff;
    font-weight: bold;
}
QPushButton#PrimaryBtn:hover {
    background-color: #3b82f6;
}
QPushButton#DangerBtn {
    background-color: #334155;
    border: 1px solid #475569;
    color: #f8fafc;
}
QPushButton#DangerBtn:hover {
    background-color: #475569;
}
QPushButton#SuccessBtn {
    background-color: #0284c7;
    border: 1px solid #0ea5e9;
    color: #ffffff;
    font-weight: bold;
}
QPushButton#SuccessBtn:hover {
    background-color: #0ea5e9;
}
QLineEdit, QComboBox, QSpinBox, QDoubleSpinBox, QTextEdit, QPlainTextEdit {
    background-color: #0b0f19;
    color: #e2e8f0;
    border: 1px solid #334155;
    border-radius: 6px;
    padding: 5px 8px;
}
QLineEdit:focus, QComboBox:focus, QSpinBox:focus, QDoubleSpinBox:focus, QTextEdit:focus, QPlainTextEdit:focus {
    border-color: #3b82f6;
}
QComboBox::drop-down {
    border: none;
    width: 22px;
}
QTableWidget {
    background-color: #0b0f19;
    alternate-background-color: #111827;
    gridline-color: #1e293b;
    border: 1px solid #1e293b;
    border-radius: 6px;
    selection-background-color: #1e3a5f;
    selection-color: #f8fafc;
}
QTableWidget::item {
    padding: 4px 6px;
}
QHeaderView::section {
    background-color: #111827;
    color: #94a3b8;
    border: none;
    border-bottom: 1px solid #1e293b;
    border-right: 1px solid #1e293b;
    padding: 6px 8px;
    font-weight: bold;
}
QTabWidget::pane {
    border: 1px solid #1e293b;
    border-radius: 6px;
    background-color: #0b0f19;
    top: -1px;
}
QTabBar::tab {
    background-color: #111827;
    color: #94a3b8;
    padding: 7px 14px;
    border: 1px solid #1e293b;
    border-bottom: none;
    border-top-left-radius: 6px;
    border-top-right-radius: 6px;
    margin-right: 2px;
}
QTabBar::tab:hover {
    color: #e2e8f0;
    background-color: #172033;
}
QTabBar::tab:selected {
    background-color: #0b0f19;
    color: #60a5fa;
    border-bottom: 2px solid #3b82f6;
    font-weight: bold;
}
QProgressBar {
    background-color: #0f172a;
    border: 1px solid #1e293b;
    border-radius: 4px;
    text-align: center;
    height: 14px;
    font-size: 11px;
    color: #e2e8f0;
}
QProgressBar::chunk {
    background-color: #2563eb;
    border-radius: 3px;
}
QSplitter::handle {
    background-color: #1e293b;
}
QSplitter::handle:horizontal {
    width: 3px;
}
QSplitter::handle:vertical {
    height: 3px;
}
QScrollBar:vertical {
    background: #0b0f19;
    width: 8px;
    margin: 0px;
}
QScrollBar::handle:vertical {
    background: #334155;
    border-radius: 4px;
    min-height: 24px;
}
QScrollBar::handle:vertical:hover {
    background: #475569;
}
QScrollBar:horizontal {
    background: #0b0f19;
    height: 8px;
    margin: 0px;
}
QScrollBar::handle:horizontal {
    background: #334155;
    border-radius: 4px;
    min-width: 24px;
}
QScrollBar::handle:horizontal:hover {
    background: #475569;
}
QScrollBar::add-line, QScrollBar::sub-line {
    height: 0px;
    width: 0px;
}
QStatusBar {
    background-color: #0f1624;
    color: #94a3b8;
    border-top: 1px solid #1e293b;
    font-size: 12px;
}
"""

COLOR_UP = "#ef4444"     # 红色：A股上涨、正收益、盈利、买入方向
COLOR_DOWN = "#22c55e"   # 绿色：A股下跌、负收益、亏损
COLOR_FLAT = "#9ca3af"   # 灰色：持平、无变化、暂无数据
COLOR_WARN = "#f59e0b"   # 橙黄色：警告、等待、注意风险
