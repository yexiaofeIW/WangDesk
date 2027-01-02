#!/usr/bin/env python3
"""RustDesk OSS 管理后台 + 兼容 RustDesk 客户端的 Pro API 子集。

只用 Python 标准库（Python 3.10+）。功能:
- 管理台 Web UI（/）
- 账号登录（/api/login, /api/logout, /api/currentUser）
- 客户端心跳/系统信息（/api/heartbeat, /api/sysinfo, /api/sysinfo_ver）→ 设备在线状态
- 集中配置下发：心跳响应里的 strategy.config_options
- 共享地址簿/个人地址簿（/api/ab/*）
- 设备分组 / 用户列表 / 设备列表（/api/device-group/accessible, /api/users, /api/peers）
- 管理后台接口（/api/admin/*）
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import html
import io
import ipaddress
import json
import os
import re
import secrets
import sqlite3
import ssl
import sys
import threading
import time
import traceback
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, unquote, urlparse
from urllib import error as urllib_error
from urllib import request as urllib_request
from urllib.parse import urlencode

ONLINE_WINDOW_SEC = 50  # 客户端空闲心跳默认 15s，留余量
PBKDF2_ROUNDS = 120_000
SHARED_BOOK_GUID = "shared-company"
SHARED_BOOK_NAME = "公司共享地址簿"
MAX_BODY = 2 * 1024 * 1024
MAX_CLIENT_PACKAGE = 256 * 1024 * 1024
CLIENT_PLATFORMS = ("windows", "macos", "android")
DINGTALK_STATE_TTL = 300
DINGTALK_STATES = {}
DINGTALK_STATES_LOCK = threading.Lock()
INVITE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

# 集中下发的可选配置（客户端 1.5.5 接受的常见选项，来自 libs/base/src/config/keys.rs）
COMMON_OPTIONS = [
    ("enable-audio", "Y", "允许音频"),
    ("enable-clipboard", "Y", "允许剪贴板"),
    ("enable-file-transfer", "Y", "允许文件传输"),
    ("enable-tunnel", "Y", "允许隧道"),
    ("enable-remote-restart", "Y", "允许远程重启"),
    ("disable-change-id", "N", "禁止修改本机 ID"),
    ("enable-hwcodec", "Y", "启用硬件编解码"),
    ("show_remote_cursor", "Y", "显示远程鼠标指针"),
    ("view_only", "N", "仅观看（禁止控制）"),
]


# ---------------------------------------------------------------------------
# 工具函数
# ---------------------------------------------------------------------------
def now_ts() -> int:
    return int(time.time())


def load_env_file(path: Path) -> None:
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return
    for raw in lines:
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if key.startswith("RD_"):
            os.environ.setdefault(key, value.strip().strip('"').strip("'"))


ADMIN_LAN_ONLY_PATHS = {
    "/api/login",
    "/api/login-options",
    "/api/logout",
    "/api/currentUser",
}


def is_admin_surface(path: str) -> bool:
    if path.startswith("/api/"):
        return path.startswith("/api/admin/") or path in ADMIN_LAN_ONLY_PATHS
    return True


def admin_access_allowed(client_ip: str) -> bool:
    enabled = os.environ.get("RD_ADMIN_LAN_ONLY", "").strip().lower()
    if enabled not in ("1", "true", "yes", "on"):
        return True
    try:
        ip = ipaddress.ip_address(client_ip)
    except ValueError:
        return False
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped:
        ip = ip.ipv4_mapped
    if ip.is_loopback:
        return True
    for part in os.environ.get("RD_ADMIN_LAN_CIDRS", "192.168.5.0/24").split(","):
        part = part.strip()
        if not part:
            continue
        try:
            if ip in ipaddress.ip_network(part, strict=False):
                return True
        except ValueError:
            continue
    return False


def hash_password(password: str) -> str:
    salt = secrets.token_hex(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), bytes.fromhex(salt), PBKDF2_ROUNDS)
    return f"pbkdf2_sha256${PBKDF2_ROUNDS}${salt}${digest.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        algo, rounds, salt, expected = stored.split("$")
        if algo != "pbkdf2_sha256":
            return False
        digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), bytes.fromhex(salt), int(rounds)).hex()
        return secrets.compare_digest(digest, expected)
    except Exception:
        return False


class DingTalkError(Exception):
    pass


def dingtalk_oauth_config():
    client_id = os.environ.get("RD_DINGTALK_CLIENT_ID", "").strip()
    client_secret = os.environ.get("RD_DINGTALK_CLIENT_SECRET", "").strip()
    corp_id = os.environ.get("RD_DINGTALK_CORP_ID", "").strip()
    redirect_uri = os.environ.get("RD_DINGTALK_REDIRECT_URI", "").strip()
    if not (client_id and client_secret and corp_id and redirect_uri):
        return None
    return {
        "clientId": client_id,
        "clientSecret": client_secret,
        "corpId": corp_id,
        "redirectUri": redirect_uri,
    }


def dingtalk_authorize_url(config, state: str) -> str:
    query = urlencode(
        {
            "redirect_uri": config["redirectUri"],
            "response_type": "code",
            "client_id": config["clientId"],
            "scope": "openid corpid",
            "corpId": config["corpId"],
            "state": state,
            "prompt": "consent",
        },
        quote_via=quote,
    )
    return "https://login.dingtalk.com/oauth2/auth?" + query


def dingtalk_http_json(method: str, url: str, payload=None, access_token: str = ""):
    data = None
    headers = {"Accept": "application/json"}
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if access_token:
        headers["x-acs-dingtalk-access-token"] = access_token
    request = urllib_request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib_request.urlopen(request, timeout=15) as response:
            body = response.read().decode("utf-8")
            return json.loads(body) if body else {}
    except urllib_error.HTTPError as err:
        try:
            data = json.loads(err.read().decode("utf-8"))
        except Exception:
            data = {}
        raise DingTalkError(
            str(data.get("message") or data.get("code") or "钉钉服务请求失败")
        )
    except DingTalkError:
        raise
    except Exception:
        traceback.print_exc()
        raise DingTalkError("暂时无法连接钉钉服务")


def dingtalk_api_base() -> str:
    return os.environ.get("RD_DINGTALK_API_BASE", "https://api.dingtalk.com").rstrip("/")


def dingtalk_exchange_code(config, code: str) -> str:
    data = dingtalk_http_json(
        "POST",
        dingtalk_api_base() + "/v1.0/oauth2/userAccessToken",
        {
            "clientId": config["clientId"],
            "clientSecret": config["clientSecret"],
            "code": code,
            "grantType": "authorization_code",
        },
    )
    access_token = str(data.get("accessToken") or "").strip()
    if not access_token:
        raise DingTalkError("钉钉授权未返回访问凭证")
    if str(data.get("corpId") or "").strip() != config["corpId"]:
        raise DingTalkError("仅允许本企业成员登录")
    return access_token


def dingtalk_user_info(access_token: str) -> dict:
    return dingtalk_http_json(
        "GET",
        dingtalk_api_base() + "/v1.0/contact/users/me",
        access_token=access_token,
    )


def dingtalk_robot_config():
    base = dingtalk_oauth_config()
    if not base:
        return None
    robot_code = os.environ.get("RD_DINGTALK_ROBOT_CODE", "").strip()
    open_conversation_id = os.environ.get(
        "RD_DINGTALK_OPEN_CONVERSATION_ID", ""
    ).strip()
    if not robot_code or not open_conversation_id:
        return None
    return {
        **base,
        "robotCode": robot_code,
        "openConversationId": open_conversation_id,
    }


def dingtalk_app_access_token(config) -> str:
    data = dingtalk_http_json(
        "POST",
        dingtalk_api_base() + "/v1.0/oauth2/accessToken",
        {
            "appKey": config["clientId"],
            "appSecret": config["clientSecret"],
        },
    )
    token = str(data.get("accessToken") or "").strip()
    if not token:
        raise DingTalkError("钉钉应用未返回企业访问凭证")
    return token


def dingtalk_send_group_markdown(config, title: str, text: str) -> dict:
    access_token = dingtalk_app_access_token(config)
    return dingtalk_http_json(
        "POST",
        dingtalk_api_base() + "/v1.0/robot/groupMessages/send",
        {
            "robotCode": config["robotCode"],
            "openConversationId": config["openConversationId"],
            "msgKey": "sampleMarkdown",
            "msgParam": json.dumps(
                {"title": title, "text": text}, ensure_ascii=False
            ),
        },
        access_token=access_token,
    )


def make_personal_guid(user_id: int) -> str:
    return f"p-{user_id}"


def make_invite_code(length: int = 10) -> str:
    return "".join(secrets.choice(INVITE_ALPHABET) for _ in range(length))


def platform_from_os(os_str: str) -> str:
    os_str = (os_str or "").strip()
    first = os_str.split(" / ")[0].strip()
    low = first.lower()
    if "windows" in low:
        return "Windows"
    if "linux" in low or "ubuntu" in low or "debian" in low:
        return "Linux"
    if "macos" in low or "mac" == low:
        return "MacOS"
    if "android" in low:
        return "Android"
    return first or ""


# ---------------------------------------------------------------------------
# 数据库
# ---------------------------------------------------------------------------
SCHEMA = """
CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    username TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL DEFAULT '',
    password_hash TEXT NOT NULL,
    has_password INTEGER NOT NULL DEFAULT 1,
    is_admin INTEGER NOT NULL DEFAULT 0,
    disabled INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS tokens (
    token TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL,
    created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS dingtalk_bindings (
    union_id TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL UNIQUE,
    nick TEXT NOT NULL DEFAULT '',
    bound_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS invites (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    code TEXT NOT NULL UNIQUE,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL DEFAULT 0,
    max_uses INTEGER NOT NULL DEFAULT 0,
    used_count INTEGER NOT NULL DEFAULT 0,
    revoked INTEGER NOT NULL DEFAULT 0,
    created_by TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS device_groups (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    note TEXT NOT NULL DEFAULT '',
    strategy_id INTEGER,
    created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS strategies (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    description TEXT NOT NULL DEFAULT '',
    config_options TEXT NOT NULL DEFAULT '{}',
    is_default INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS devices (
    id TEXT PRIMARY KEY,
    uuid TEXT NOT NULL DEFAULT '',
    version TEXT NOT NULL DEFAULT '',
    hostname TEXT NOT NULL DEFAULT '',
    username TEXT NOT NULL DEFAULT '',
    os TEXT NOT NULL DEFAULT '',
    cpu TEXT NOT NULL DEFAULT '',
    memory TEXT NOT NULL DEFAULT '',
    info_json TEXT NOT NULL DEFAULT '{}',
    first_seen INTEGER NOT NULL,
    last_seen INTEGER NOT NULL,
    last_ip TEXT NOT NULL DEFAULT '',
    conn_count INTEGER NOT NULL DEFAULT 0,
    alias TEXT NOT NULL DEFAULT '',
    note TEXT NOT NULL DEFAULT '',
    owner TEXT NOT NULL DEFAULT '',
    department TEXT NOT NULL DEFAULT '',
    location TEXT NOT NULL DEFAULT '',
    group_id INTEGER,
    strategy_id INTEGER
);
CREATE TABLE IF NOT EXISTS audit (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts INTEGER NOT NULL,
    actor TEXT NOT NULL DEFAULT '',
    action TEXT NOT NULL,
    target TEXT NOT NULL DEFAULT '',
    detail TEXT NOT NULL DEFAULT '',
    ip TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS idx_audit_ts ON audit(ts);
CREATE TABLE IF NOT EXISTS address_books (
    guid TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    owner TEXT NOT NULL DEFAULT '',
    note TEXT NOT NULL DEFAULT '',
    rule INTEGER NOT NULL DEFAULT 3,
    kind TEXT NOT NULL DEFAULT 'shared',
    created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS ab_peers (
    book_guid TEXT NOT NULL,
    id TEXT NOT NULL,
    data TEXT NOT NULL DEFAULT '{}',
    PRIMARY KEY (book_guid, id)
);
CREATE TABLE IF NOT EXISTS ab_tags (
    book_guid TEXT NOT NULL,
    name TEXT NOT NULL,
    color INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (book_guid, name)
);
CREATE TABLE IF NOT EXISTS client_package_versions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    platform TEXT NOT NULL,
    filename TEXT NOT NULL,
    stored_name TEXT NOT NULL,
    version TEXT NOT NULL,
    build_date TEXT NOT NULL DEFAULT '',
    size INTEGER NOT NULL,
    sha256 TEXT NOT NULL,
    uploaded_at INTEGER NOT NULL,
    uploaded_by TEXT NOT NULL,
    release_notes TEXT NOT NULL DEFAULT '',
    notified_at INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_client_package_versions_platform
    ON client_package_versions(platform, uploaded_at DESC, id DESC);
"""


class Database:
    def __init__(self, path: str):
        self.path = str(path)
        Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        self.lock = threading.RLock()
        self.conn = sqlite3.connect(self.path, check_same_thread=False)
        self.conn.row_factory = sqlite3.Row
        with self.lock:
            self.conn.execute("PRAGMA journal_mode=WAL")
            self.conn.execute("PRAGMA foreign_keys=ON")
            self.conn.executescript(SCHEMA)
            self._migrate_client_packages()
            self._migrate_user_password_state()
            self._migrate_client_package_notes()
            self.conn.commit()
        self.ensure_system_records()

    def _migrate_client_packages(self):
        legacy = (
            ("client_package", "SELECT *, 'windows' AS platform FROM client_package WHERE id=1"),
            ("client_packages", "SELECT * FROM client_packages"),
        )
        for table, sql in legacy:
            old = self.conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table' AND name=?", (table,)
            ).fetchone()
            if not old:
                continue
            for row in self.conn.execute(sql).fetchall():
                known = self.conn.execute(
                    "SELECT 1 FROM client_package_versions "
                    "WHERE platform=? AND filename=? AND version=? AND sha256=?",
                    (row["platform"], row["filename"], row["version"], row["sha256"]),
                ).fetchone()
                if not known:
                    self.conn.execute(
                        "INSERT INTO client_package_versions"
                        "(platform,filename,stored_name,version,build_date,size,sha256,uploaded_at,uploaded_by) "
                        "VALUES(?,?,?,?,?,?,?,?,?)",
                        (row["platform"], row["filename"], row["stored_name"], row["version"],
                         row["build_date"], row["size"], row["sha256"], row["uploaded_at"],
                         row["uploaded_by"]),
                    )
            self.conn.execute("DROP TABLE " + table)

    def q(self, sql: str, args=()):
        with self.lock:
            return [dict(r) for r in self.conn.execute(sql, args).fetchall()]

    def _migrate_user_password_state(self):
        columns = {
            row[1] for row in self.conn.execute("PRAGMA table_info(users)").fetchall()
        }
        if "has_password" in columns:
            return
        self.conn.execute(
            "ALTER TABLE users ADD COLUMN has_password INTEGER NOT NULL DEFAULT 1"
        )
        self.conn.execute(
            "UPDATE users SET has_password=0 WHERE username LIKE 'dingtalk!_%' ESCAPE '!'"
        )

    def _migrate_client_package_notes(self):
        columns = {
            row[1]
            for row in self.conn.execute(
                "PRAGMA table_info(client_package_versions)"
            ).fetchall()
        }
        if "release_notes" not in columns:
            self.conn.execute(
                "ALTER TABLE client_package_versions "
                "ADD COLUMN release_notes TEXT NOT NULL DEFAULT ''"
            )
        if "notified_at" not in columns:
            self.conn.execute(
                "ALTER TABLE client_package_versions "
                "ADD COLUMN notified_at INTEGER NOT NULL DEFAULT 0"
            )

    def one(self, sql: str, args=()):
        with self.lock:
            r = self.conn.execute(sql, args).fetchone()
            return dict(r) if r else None

    def exec(self, sql: str, args=()):
        with self.lock:
            cur = self.conn.execute(sql, args)
            self.conn.commit()
            return cur

    def ensure_system_records(self):
        with self.lock:
            if not self.one("SELECT guid FROM address_books WHERE guid=?", (SHARED_BOOK_GUID,)):
                self.conn.execute(
                    "INSERT INTO address_books(guid,name,owner,note,rule,kind,created_at) VALUES(?,?,?,?,?,?,?)",
                    (SHARED_BOOK_GUID, SHARED_BOOK_NAME, "", "公司所有已登录用户共享", 3, "shared", now_ts()),
                )
                self.conn.commit()

    # ----- audit -----
    def audit(self, actor: str, action: str, target: str = "", detail: str = "", ip: str = ""):
        try:
            self.exec(
                "INSERT INTO audit(ts,actor,action,target,detail,ip) VALUES(?,?,?,?,?,?)",
                (now_ts(), actor or "", action, str(target or "")[:300], str(detail or "")[:1000], ip or ""),
            )
        except Exception:
            traceback.print_exc()

    # ----- users -----
    def create_user(self, username: str, password: str, display_name: str = "", is_admin: bool = False) -> int:
        username = username.strip()
        if not username:
            raise ValueError("username is required")
        if len(password) < 6:
            raise ValueError("password must be at least 6 characters")
        with self.lock:
            cur = self.conn.execute(
                "INSERT INTO users(username,display_name,password_hash,is_admin,created_at) VALUES(?,?,?,?,?)",
                (username, display_name or username, hash_password(password), 1 if is_admin else 0, now_ts()),
            )
            uid = cur.lastrowid
            self.conn.execute(
                "INSERT OR IGNORE INTO address_books(guid,name,owner,note,rule,kind,created_at) VALUES(?,?,?,?,?,?,?)",
                (make_personal_guid(uid), "个人地址簿", username, "", 3, "personal", now_ts()),
            )
            self.conn.commit()
            return uid

    def user_public(self, row) -> dict:
        return {
            "name": row["username"],
            "display_name": row["display_name"] or row["username"],
            "avatar": "",
            "email": "",
            "note": "",
            "verifier": "",
            "status": 0 if row["disabled"] else 1,
            "is_admin": bool(row["is_admin"]),
        }

    def create_token(self, user_id: int) -> str:
        token = secrets.token_urlsafe(32)
        self.exec("INSERT INTO tokens(token,user_id,created_at) VALUES(?,?,?)", (token, user_id, now_ts()))
        return token

    def user_by_token(self, token: str):
        if not token:
            return None
        return self.one(
            "SELECT u.* FROM tokens t JOIN users u ON u.id=t.user_id WHERE t.token=? AND u.disabled=0",
            (token,),
        )

    # ----- invites -----
    def invite_view(self, row, now=None):
        item = dict(row)
        now = now_ts() if now is None else now
        expires_at = int(item.get("expires_at") or 0)
        max_uses = int(item.get("max_uses") or 0)
        used_count = int(item.get("used_count") or 0)
        if item.get("revoked"):
            status = "revoked"
        elif expires_at and expires_at <= now:
            status = "expired"
        elif max_uses and used_count >= max_uses:
            status = "exhausted"
        else:
            status = "active"
        item["expires_at"] = expires_at
        item["max_uses"] = max_uses
        item["used_count"] = used_count
        item["status"] = status
        item["active"] = status == "active"
        return item

    def create_invite(self, max_uses: int, expires_days: int, created_by: str):
        now = now_ts()
        expires_at = now + expires_days * 86400 if expires_days else 0
        with self.lock:
            for _ in range(20):
                code = make_invite_code()
                if self.one("SELECT id FROM invites WHERE code=?", (code,)):
                    continue
                cur = self.conn.execute(
                    "INSERT INTO invites(code,created_at,expires_at,max_uses,used_count,created_by) "
                    "VALUES(?,?,?,?,0,?)",
                    (code, now, expires_at, max_uses, created_by),
                )
                self.conn.commit()
                return self.one("SELECT * FROM invites WHERE id=?", (cur.lastrowid,))
        raise RuntimeError("unable to generate a unique invite code")

    def invite_usable(self, invite_code: str, now=None):
        now = now_ts() if now is None else now
        inv = self.one("SELECT * FROM invites WHERE code=?", (invite_code,))
        if not inv or inv.get("revoked"):
            raise ValueError("邀请码无效或已失效")
        if inv.get("expires_at") and int(inv["expires_at"]) <= now:
            raise ValueError("邀请码已过期")
        if inv.get("max_uses") and int(inv["used_count"]) >= int(inv["max_uses"]):
            raise ValueError("邀请码使用次数已达上限")
        return inv

    def register_with_invite(self, invite_code: str, username: str, password: str,
                             display_name: str = "") -> int:
        now = now_ts()
        with self.lock:
            inv = self.invite_usable(invite_code, now)
            if self.one("SELECT id FROM users WHERE username=?", (username,)):
                raise sqlite3.IntegrityError("username exists")
            uid = self.create_user(username, password, display_name, False)
            cur = self.conn.execute(
                "UPDATE invites SET used_count=used_count+1 WHERE id=? "
                "AND revoked=0 AND (expires_at=0 OR expires_at>?) "
                "AND (max_uses=0 OR used_count<max_uses)",
                (inv["id"], now),
            )
            if cur.rowcount != 1:
                self.conn.rollback()
                raise ValueError("邀请码已失效")
            self.conn.commit()
            return uid

    # ----- devices -----
    def device_view(self, d: dict, groups_by_id=None) -> dict:
        now = now_ts()
        online = (now - int(d.get("last_seen") or 0)) <= ONLINE_WINDOW_SEC
        gname = ""
        if d.get("group_id") and groups_by_id is not None:
            g = groups_by_id.get(d["group_id"])
            gname = g["name"] if g else ""
        out = dict(d)
        out["online"] = bool(online)
        out["group_name"] = gname
        out["last_seen_ago"] = max(0, now - int(d.get("last_seen") or 0))
        return out

    # ----- strategy -----
    def resolve_strategy(self, device_id: str):
        d = self.one("SELECT strategy_id, group_id FROM devices WHERE id=?", (device_id,))
        sid = d["strategy_id"] if d else None
        if not sid and d and d.get("group_id"):
            g = self.one("SELECT strategy_id FROM device_groups WHERE id=?", (d["group_id"],))
            sid = g["strategy_id"] if g else None
        s = None
        if sid:
            s = self.one("SELECT * FROM strategies WHERE id=?", (sid,))
        if not s:
            s = self.one("SELECT * FROM strategies WHERE is_default=1 ORDER BY id LIMIT 1")
        return s

    # ----- AB helpers -----
    def ensure_ab_peer_from_device(self, dev: dict):
        """把设备自动补进共享地址簿（只补不覆盖用户手动改过的内容）。"""
        did = dev["id"]
        existing = self.one("SELECT data FROM ab_peers WHERE book_guid=? AND id=?", (SHARED_BOOK_GUID, did))
        if existing:
            return
        data = {
            "id": did,
            "alias": dev.get("alias") or dev.get("hostname") or "",
            "hash": "",
            "password": "",
            "username": dev.get("username") or "",
            "hostname": dev.get("hostname") or "",
            "platform": platform_from_os(dev.get("os") or ""),
            "tags": [],
            "forceAlwaysRelay": "false",
            "rdpPort": "",
            "rdpUsername": "",
            "loginName": "",
            "device_group_name": "",
            "note": dev.get("note") or "",
            "same_server": True,
        }
        self.exec("INSERT OR IGNORE INTO ab_peers(book_guid,id,data) VALUES(?,?,?)",
                  (SHARED_BOOK_GUID, did, json.dumps(data, ensure_ascii=False)))


# ---------------------------------------------------------------------------
# HTTP 处理
# ---------------------------------------------------------------------------
class Handler(BaseHTTPRequestHandler):
    server_version = "RustDeskAdmin/1.0"
    protocol_version = "HTTP/1.1"

    # ----- helpers -----
    @property
    def db(self):
        return self.server.db

    def log_message(self, fmt, *args):
        # 只记方法和路径，不把 token 等写进日志
        sys.stderr.write("%s %s\n" % (self.log_date_time_string(), fmt % args))

    def _send(self, code: int, body: bytes, ctype: str):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if body:
            self.wfile.write(body)

    def json(self, code: int, obj):
        self._send(code, json.dumps(obj, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8")

    def empty(self, code: int = 200):
        self._send(code, b"", "application/json")

    def text(self, code: int, s: str):
        self._send(code, s.encode("utf-8"), "text/plain; charset=utf-8")

    def read_json(self):
        try:
            n = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            n = 0
        if n < 0 or n > MAX_BODY:
            return None
        raw = self.rfile.read(n) if n else b""
        if not raw:
            return {}
        try:
            return json.loads(raw.decode("utf-8"))
        except Exception:
            return None

    def bearer(self, prefix: str = "Bearer "):
        h = self.headers.get("Authorization") or ""
        if h.startswith(prefix):
            return h[len(prefix):].strip()
        return ""

    def current_user(self):
        return self.db.user_by_token(self.bearer())

    def require_user(self):
        u = self.current_user()
        if not u:
            self.json(401, {"error": "Unauthorized"})
            return None
        return u

    def require_admin(self):
        u = self.require_user()
        if not u:
            return None
        if not u["is_admin"]:
            self.json(403, {"error": "Admin required!"})
            return None
        return u

    # ----- dispatch -----
    def do_GET(self):
        self.dispatch("GET")

    def do_POST(self):
        self.dispatch("POST")

    def do_PUT(self):
        self.dispatch("PUT")

    def do_PATCH(self):
        self.dispatch("PATCH")

    def do_DELETE(self):
        self.dispatch("DELETE")

    def dispatch(self, method: str):
        try:
            parsed = urlparse(self.path)
            path = parsed.path.rstrip("/") or "/"
            qs = parse_qs(parsed.query)
            if path == "/download/client":
                if method == "GET":
                    self.download_client_package("windows")
                else:
                    self.json(405, {"error": "method not allowed"})
                return
            if path.startswith("/download/client/version/"):
                version_id = path.rsplit("/", 1)[-1]
                if method != "GET":
                    self.json(405, {"error": "method not allowed"})
                elif not version_id.isdigit():
                    self.json(404, {"error": "client version not found"})
                else:
                    self.download_client_package_version(int(version_id))
                return
            if path.startswith("/download/client/"):
                platform = path.rsplit("/", 1)[-1].lower()
                if platform not in CLIENT_PLATFORMS:
                    self.json(404, {"error": "client platform not found"})
                    return
                if method == "GET":
                    self.download_client_package(platform)
                else:
                    self.json(405, {"error": "method not allowed"})
                return
            if is_admin_surface(path) and not admin_access_allowed(self.client_address[0]):
                self.json(403, {"error": "admin access is restricted to the local network"})
                return
            if path.startswith("/api/"):
                if not self.route_api(method, path, qs):
                    self.json(404, {"error": "not found"})
            else:
                if method != "GET":
                    self.json(405, {"error": "method not allowed"})
                else:
                    self.serve_static(path)
        except BrokenPipeError:
            pass
        except Exception:
            traceback.print_exc()
            try:
                self.json(500, {"error": "internal server error"})
            except Exception:
                pass

    # ----- static -----
    def serve_static(self, path: str):
        root = Path(self.server.static_dir).resolve()
        if path == "/" or path == "":
            path = "/index.html"
        if path == "/favicon.ico":
            self.send_response(204)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        rel = path.lstrip("/")
        f = (root / rel).resolve()
        try:
            f.relative_to(root)
        except ValueError:
            return self.json(404, {"error": "not found"})
        if not f.is_file():
            return self.json(404, {"error": "not found"})
        ct = "application/octet-stream"
        if f.suffix == ".html":
            ct = "text/html; charset=utf-8"
        elif f.suffix == ".js":
            ct = "application/javascript; charset=utf-8"
        elif f.suffix == ".css":
            ct = "text/css; charset=utf-8"
        elif f.suffix == ".svg":
            ct = "image/svg+xml"
        elif f.suffix == ".png":
            ct = "image/png"
        self._send(200, f.read_bytes(), ct)

    # ----- API routing -----
    def route_api(self, method: str, path: str, qs) -> bool:
        # --- Managed client API ---
        if path == "/api/client/bootstrap" and method == "GET":
            self.client_bootstrap()
            return True
        if path == "/api/client/latest-version" and method == "GET":
            self.client_latest_version(qs)
            return True
        if path == "/api/client/dingtalk/login/start" and method == "POST":
            self.client_dingtalk_start("login")
            return True
        if path == "/api/client/dingtalk/bind/start" and method == "POST":
            self.client_dingtalk_start("bind")
            return True
        if path == "/api/client/dingtalk/poll" and method == "GET":
            self.client_dingtalk_poll(qs)
            return True
        if path == "/api/client/dingtalk/callback" and method == "GET":
            self.client_dingtalk_callback(qs)
            return True
        if path == "/api/client/dingtalk/binding" and method == "GET":
            self.client_dingtalk_binding()
            return True
        if path == "/api/client/account/password" and method == "POST":
            self.client_set_password()
            return True
        if path == "/api/client/login" and method == "POST":
            self.client_login()
            return True
        if path == "/api/client/register" and method == "POST":
            self.client_register()
            return True
        if path == "/api/client/invite/verify" and method == "POST":
            self.client_verify_invite()
            return True
        if path == "/api/client/devices" and method == "GET":
            self.client_devices()
            return True
        if path == "/api/client/devices/bind" and method == "POST":
            self.client_bind_device()
            return True
        if path == "/api/client/devices/check-id" and method == "POST":
            self.client_check_device_id()
            return True
        if path == "/api/client/logout" and method == "POST":
            self.client_logout()
            return True

        # --- RustDesk client API ---
        if path == "/api/login-options" and method == "GET":
            self.json(200, [])  # 没配置第三方登录方式
            return True
        if path == "/api/login" and method == "POST":
            self.api_login()
            return True
        if path == "/api/logout" and method == "POST":
            self.api_logout()
            return True
        if path == "/api/currentUser" and method == "POST":
            self.api_current_user()
            return True
        if path == "/api/heartbeat" and method == "POST":
            self.api_heartbeat()
            return True
        if path == "/api/sysinfo" and method == "POST":
            self.api_sysinfo()
            return True
        if path == "/api/sysinfo_ver" and method == "POST":
            self.text(200, "1")
            return True
        if path == "/api/users" and method == "GET":
            self.api_users_list()
            return True
        if path == "/api/device-group/accessible" and method == "GET":
            self.api_groups_accessible()
            return True
        if path == "/api/peers" and method == "GET":
            self.api_peers_list()
            return True
        if path.startswith("/api/ab"):
            return self.route_ab(method, path)
        if path == "/api/audit" and method in ("PUT", "POST"):
            # 客户端结束会话时可给审计添加备注，这里只记录
            data = self.read_json() or {}
            self.db.audit("client", "audit_note", data.get("guid", ""), data.get("note", ""), self.client_address[0])
            self.empty(200)
            return True

        # --- 管理后台 API ---
        if path.startswith("/api/admin/"):
            self.poll_hbbs_events()
        if path == "/api/admin/summary" and method == "GET":
            self.admin_summary()
            return True
        if path == "/api/admin/devices" and method == "GET":
            self.admin_devices()
            return True
        m = re.fullmatch(r"/api/admin/devices/([^/]+)", path)
        if m and method in ("PATCH", "PUT"):
            self.admin_device_patch(m.group(1))
            return True
        if path == "/api/admin/groups":
            if method == "GET":
                self.admin_groups_list()
            elif method == "POST":
                self.admin_group_create()
            else:
                return False
            return True
        m = re.fullmatch(r"/api/admin/groups/(\d+)", path)
        if m and method in ("PATCH", "PUT"):
            self.admin_group_patch(int(m.group(1)))
            return True
        if m and method == "DELETE":
            self.admin_group_delete(int(m.group(1)))
            return True
        if path == "/api/admin/strategies":
            if method == "GET":
                self.admin_strategies_list()
            elif method == "POST":
                self.admin_strategy_create()
            else:
                return False
            return True
        m = re.fullmatch(r"/api/admin/strategies/(\d+)", path)
        if m and method in ("PATCH", "PUT"):
            self.admin_strategy_patch(int(m.group(1)))
            return True
        if m and method == "DELETE":
            self.admin_strategy_delete(int(m.group(1)))
            return True
        if path == "/api/admin/audit" and method == "GET":
            self.admin_audit()
            return True
        if path == "/api/admin/users":
            if method == "GET":
                self.admin_users_list()
            elif method == "POST":
                self.admin_user_create()
            else:
                return False
            return True
        m = re.fullmatch(r"/api/admin/users/(\d+)", path)
        if m and method in ("PATCH", "PUT"):
            self.admin_user_patch(int(m.group(1)))
            return True
        if m and method == "DELETE":
            self.admin_user_delete(int(m.group(1)))
            return True
        if path == "/api/admin/invites":
            if method == "GET":
                self.admin_invites_list()
            elif method == "POST":
                self.admin_invite_create()
            else:
                return False
            return True
        m = re.fullmatch(r"/api/admin/invites/(\d+)", path)
        if m and method in ("PATCH", "PUT"):
            self.admin_invite_patch(int(m.group(1)))
            return True
        if path == "/api/admin/addressbooks" and method == "GET":
            self.admin_books_list()
            return True
        if path == "/api/admin/options" and method == "GET":
            self.json(200, {"common_options": [{"key": k, "default": d, "label": l} for k, d, l in COMMON_OPTIONS]})
            return True
        if path == "/api/admin/client-package":
            if method == "GET":
                self.admin_client_package_get()
            elif method == "POST":
                self.admin_client_package_upload()
            else:
                return False
            return True
        if path == "/api/admin/client-packages" and method == "GET":
            self.admin_client_packages_get()
            return True
        m = re.fullmatch(r"/api/admin/client-packages/(windows|macos|android)", path)
        if m and method == "POST":
            self.admin_client_package_upload(m.group(1))
            return True
        m = re.fullmatch(r"/api/admin/client-packages/(windows|macos|android)/(\d+)", path)
        if m and method in ("PATCH", "PUT"):
            self.admin_client_package_notes(m.group(1), int(m.group(2)))
            return True
        if m and method == "DELETE":
            self.admin_client_package_delete(m.group(1), int(m.group(2)))
            return True
        m = re.fullmatch(
            r"/api/admin/client-packages/(windows|macos|android)/(\d+)/notify", path
        )
        if m and method == "POST":
            self.admin_client_package_notify(m.group(1), int(m.group(2)))
            return True
        if path == "/api/admin/options" and method in ("GET",):
            return True
        return False

    # =====================================================================
    # Managed client API（客户端服务端配置、登录、设备列表）
    # =====================================================================
    def client_bootstrap_config(self):
        def env(name: str) -> str:
            return str(os.environ.get(name) or "").strip()

        host = (self.headers.get("Host") or "").strip()
        host_only = host
        if host.startswith("["):
            host_only = host.split("]", 1)[0] + "]"
        elif ":" in host:
            host_only = host.split(":", 1)[0]

        id_server = env("RD_CLIENT_ID_SERVER") or host_only
        relay_server = env("RD_CLIENT_RELAY_SERVER") or id_server
        forwarded_proto = (self.headers.get("X-Forwarded-Proto") or "").split(",", 1)[0].strip().lower()
        if forwarded_proto not in ("http", "https"):
            forwarded_proto = "https"
        api_server = env("RD_CLIENT_API_SERVER") or (f"{forwarded_proto}://{host}" if host else "")
        public_key = env("RD_CLIENT_PUBLIC_KEY")
        if not public_key:
            key_file = env("RD_CLIENT_PUBLIC_KEY_FILE") or "/var/lib/rustdesk-server/id_ed25519.pub"
            try:
                public_key = Path(key_file).read_text(encoding="utf-8").strip()
            except OSError:
                public_key = ""
        return {
            "serverName": env("RD_CLIENT_SERVER_NAME"),
            "idServer": id_server,
            "relayServer": relay_server,
            "apiServer": api_server.rstrip("/"),
            "publicKey": public_key,
        }

    def client_bootstrap(self):
        config = self.client_bootstrap_config()
        if not config["idServer"] or not config["apiServer"] or not config["publicKey"]:
            self.json(500, {"message": "client bootstrap is not configured"})
            return
        self.json(200, config)

    def client_latest_version(self, qs):
        platform = ((qs.get("platform") or ["windows"])[0] or "windows").strip().lower()
        if platform not in CLIENT_PLATFORMS:
            self.json(400, {"message": "invalid platform"})
            return
        row = self._client_package_row(platform)
        if not row:
            self.json(404, {"message": "client package is not available"})
            return
        api_server = str(
            self.client_bootstrap_config().get("apiServer") or ""
        ).rstrip("/")
        if not api_server:
            host = (self.headers.get("Host") or "").strip()
            if host:
                api_server = "http://" + host
        download_path = (
            "/download/client"
            if platform == "windows"
            else "/download/client/" + platform
        )
        self.json(200, {
            "platform": platform,
            "version": row["version"],
            "buildDate": row["build_date"],
            "releaseNotes": row["release_notes"] or "",
            "downloadUrl": api_server + download_path,
            "size": row["size"],
            "sha256": row["sha256"],
        })

    def _dingtalk_callback_page(self, ok: bool, title: str, message: str):
        color = "#0a7d32" if ok else "#b3261e"
        body = f"""<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{html.escape(title)}</title>
<style>
body{{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#f2f4f7;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI","Microsoft YaHei",sans-serif;color:#1f2937}}
.card{{width:min(86vw,360px);padding:28px 24px;text-align:center;background:#fff;border-radius:16px;box-shadow:0 6px 24px #00000012}}
.mark{{width:44px;height:44px;line-height:44px;margin:0 auto 14px;border-radius:50%;color:#fff;font-size:26px;background:{color}}}
h1{{font-size:19px;margin:0 0 10px}}p{{font-size:14px;line-height:1.6;color:#5b6472;margin:0}}
</style></head><body><div class="card"><div class="mark">{'✓' if ok else '!'}</div>
<h1>{html.escape(title)}</h1><p>{html.escape(message)}</p></div></body></html>"""
        self._send(200, body.encode("utf-8"), "text/html; charset=utf-8")

    def _dingtalk_login_user(self, union_id: str, nick: str) -> int:
        binding = self.db.one(
            "SELECT * FROM dingtalk_bindings WHERE union_id=?", (union_id,)
        )
        if binding:
            row = self.db.one("SELECT * FROM users WHERE id=?", (binding["user_id"],))
            if not row or row["disabled"]:
                raise DingTalkError("该 WangDesk 账号已停用")
            if nick:
                self.db.exec(
                    "UPDATE dingtalk_bindings SET nick=? WHERE union_id=?",
                    (nick, union_id),
                )
            return int(row["id"])
        base = "dingtalk_" + hashlib.sha256(union_id.encode("utf-8")).hexdigest()[:10]
        uid = None
        for attempt in range(10):
            username = base if attempt == 0 else f"{base}_{attempt}"
            try:
                uid = self.db.create_user(
                    username, secrets.token_urlsafe(32), nick or "钉钉用户", False
                )
                break
            except sqlite3.IntegrityError:
                continue
        if uid is None:
            raise DingTalkError("创建 WangDesk 账号失败")
        self.db.exec("UPDATE users SET has_password=0 WHERE id=?", (uid,))
        try:
            self.db.exec(
                "INSERT INTO dingtalk_bindings(union_id,user_id,nick,bound_at) "
                "VALUES(?,?,?,?)",
                (union_id, uid, nick or "钉钉用户", now_ts()),
            )
        except sqlite3.IntegrityError:
            existing = self.db.one(
                "SELECT * FROM dingtalk_bindings WHERE union_id=?", (union_id,)
            )
            if existing:
                return int(existing["user_id"])
            raise
        return int(uid)

    def _dingtalk_bind_user(self, user_id: int, union_id: str, nick: str):
        existing = self.db.one(
            "SELECT * FROM dingtalk_bindings WHERE union_id=?", (union_id,)
        )
        if existing and int(existing["user_id"]) != int(user_id):
            raise DingTalkError("该钉钉账号已绑定其他 WangDesk 账号")
        mine = self.db.one(
            "SELECT * FROM dingtalk_bindings WHERE user_id=?", (user_id,)
        )
        if mine and mine["union_id"] != union_id:
            raise DingTalkError("当前 WangDesk 账号已绑定其他钉钉账号")
        if existing:
            self.db.exec(
                "UPDATE dingtalk_bindings SET nick=?, bound_at=? WHERE union_id=?",
                (nick or existing["nick"] or "", now_ts(), union_id),
            )
        else:
            self.db.exec(
                "INSERT INTO dingtalk_bindings(union_id,user_id,nick,bound_at) "
                "VALUES(?,?,?,?)",
                (union_id, user_id, nick or "", now_ts()),
            )

    def client_dingtalk_start(self, mode: str):
        if mode not in ("login", "bind"):
            return self.json(400, {"message": "无效的钉钉登录请求"})
        user = None
        if mode == "bind":
            user = self.require_user()
            if not user:
                return
        config = dingtalk_oauth_config()
        if not config:
            return self.json(503, {"message": "钉钉扫码登录尚未配置"})
        now = now_ts()
        state = secrets.token_urlsafe(24)
        poll_token = secrets.token_urlsafe(24)
        with DINGTALK_STATES_LOCK:
            for key in list(DINGTALK_STATES):
                if DINGTALK_STATES[key].get("expiresAt", 0) < now:
                    del DINGTALK_STATES[key]
            DINGTALK_STATES[state] = {
                "pollToken": poll_token,
                "mode": mode,
                "userId": user["id"] if user else None,
                "expiresAt": now + DINGTALK_STATE_TTL,
                "status": "pending",
                "message": "",
            }
        self.json(200, {
            "authorizeUrl": dingtalk_authorize_url(config, state),
            "state": state,
            "pollToken": poll_token,
            "expiresIn": DINGTALK_STATE_TTL,
        })

    def client_dingtalk_poll(self, qs):
        state = (qs.get("state") or [""])[0].strip()
        poll_token = (qs.get("pollToken") or [""])[0].strip()
        with DINGTALK_STATES_LOCK:
            rec = DINGTALK_STATES.get(state)
            if not rec or not secrets.compare_digest(str(rec["pollToken"]), poll_token):
                self.json(404, {"message": "扫码会话不存在"})
                return
            if rec["expiresAt"] < now_ts():
                DINGTALK_STATES.pop(state, None)
                self.json(200, {"status": "expired", "message": "二维码已过期，请重新获取"})
                return
            if rec["status"] in ("pending", "processing"):
                self.json(200, {"status": "pending"})
                return
            if rec["status"] == "error":
                DINGTALK_STATES.pop(state, None)
                self.json(200, {"status": "error", "message": rec.get("message") or "钉钉登录失败"})
                return
            if rec["status"] != "success":
                DINGTALK_STATES.pop(state, None)
                self.json(200, {"status": "error", "message": "钉钉登录状态异常"})
                return
            mode = rec["mode"]
            user_id = rec.get("userId")
            DINGTALK_STATES.pop(state, None)
        if mode == "bind":
            self.json(200, {"status": "success", "bound": True})
            return
        row = self.db.one("SELECT * FROM users WHERE id=?", (user_id,))
        if not row or row["disabled"]:
            self.json(200, {"status": "error", "message": "该 WangDesk 账号已停用"})
            return
        token = self.db.create_token(row["id"])
        self.db.audit(
            row["username"], "client_dingtalk_login", "account",
            "钉钉扫码登录成功", self.client_address[0],
        )
        self.json(200, {
            "status": "success",
            "accessToken": token,
            "user": {
                "id": str(row["id"]),
                "username": row["username"],
                "displayName": row["display_name"] or row["username"],
                "isAdmin": bool(row["is_admin"]),
                "hasPassword": bool(row["has_password"]),
            },
        })

    def client_dingtalk_callback(self, qs):
        state = (qs.get("state") or [""])[0].strip()
        auth_code = ((qs.get("authCode") or qs.get("code") or [""])[0]).strip()
        denied = (qs.get("error") or [""])[0].strip()
        if not state:
            self._dingtalk_callback_page(False, "钉钉验证失败", "缺少钉钉授权状态，请返回 WangDesk 重试。")
            return
        now = now_ts()
        with DINGTALK_STATES_LOCK:
            rec = DINGTALK_STATES.get(state)
            if not rec or rec["expiresAt"] < now:
                self._dingtalk_callback_page(False, "二维码已过期", "请返回 WangDesk，重新生成二维码。")
                return
            if rec["status"] != "pending":
                self._dingtalk_callback_page(False, "二维码已失效", "该二维码已使用或正在处理，请返回 WangDesk 重试。")
                return
            rec["status"] = "processing"
        if denied or not auth_code:
            message = "已取消钉钉授权，请返回 WangDesk 重试。" if denied else "缺少钉钉授权码，请返回 WangDesk 重试。"
            with DINGTALK_STATES_LOCK:
                rec["status"] = "error"
                rec["message"] = message
            self._dingtalk_callback_page(False, "钉钉验证失败", message)
            return
        try:
            config = dingtalk_oauth_config()
            if not config:
                raise DingTalkError("钉钉扫码登录尚未配置")
            access_token = dingtalk_exchange_code(config, auth_code)
            info = dingtalk_user_info(access_token)
            union_id = str(info.get("unionId") or info.get("unionid") or "").strip()
            if not union_id:
                raise DingTalkError("未获取到钉钉用户身份")
            nick = str(info.get("nick") or "").strip()[:64]
            if rec["mode"] == "bind":
                self._dingtalk_bind_user(int(rec["userId"]), union_id, nick)
                title = "绑定成功"
                message = "请返回 WangDesk 查看绑定状态。"
            else:
                uid = self._dingtalk_login_user(union_id, nick)
                rec["userId"] = uid
                title = "登录成功"
                message = "请返回 WangDesk 客户端。"
            with DINGTALK_STATES_LOCK:
                rec["status"] = "success"
            self._dingtalk_callback_page(True, title, message)
        except DingTalkError as exc:
            message = str(exc) or "钉钉登录失败"
            with DINGTALK_STATES_LOCK:
                rec["status"] = "error"
                rec["message"] = message
            self._dingtalk_callback_page(False, "钉钉验证失败", message)
        except Exception:
            traceback.print_exc()
            message = "钉钉登录处理失败，请稍后重试。"
            with DINGTALK_STATES_LOCK:
                rec["status"] = "error"
                rec["message"] = message
            self._dingtalk_callback_page(False, "钉钉验证失败", message)

    def client_dingtalk_binding(self):
        u = self.require_user()
        if not u:
            return
        row = self.db.one(
            "SELECT nick FROM dingtalk_bindings WHERE user_id=?", (u["id"],)
        )
        self.json(200, {"bound": bool(row), "nick": row["nick"] if row else ""})

    def client_set_password(self):
        u = self.require_user()
        if not u:
            return
        data = self.read_json()
        if not isinstance(data, dict):
            self.json(400, {"message": "invalid json"})
            return
        new_password = str(
            data.get("newPassword") or data.get("new_password") or ""
        )
        if len(new_password) < 6 or len(new_password) > 256:
            self.json(400, {"message": "密码长度需为 6-256 位"})
            return
        if u.get("has_password", 1):
            current_password = str(
                data.get("currentPassword") or data.get("current_password") or ""
            )
            if not verify_password(current_password, u["password_hash"]):
                self.json(400, {"message": "当前密码错误"})
                return
        self.db.exec(
            "UPDATE users SET password_hash=?, has_password=1 WHERE id=?",
            (hash_password(new_password), u["id"]),
        )
        self.db.audit(
            u["username"], "client_password_set", "account",
            "设置登录密码", self.client_address[0],
        )
        self.json(200, {"ok": True, "hasPassword": True})

    def client_login(self):
        data = self.read_json()
        if not isinstance(data, dict):
            self.json(400, {"message": "invalid json"})
            return
        username = str(data.get("username") or "").strip()
        password = str(data.get("password") or "")
        ip = self.client_address[0]
        row = self.db.one("SELECT * FROM users WHERE username=?", (username,))
        if not row or row["disabled"] or not verify_password(password, row["password_hash"]):
            self.db.audit(username, "client_login_failed", "account", "", ip)
            self.json(401, {"message": "用户名或密码错误"})
            return
        token = self.db.create_token(row["id"])
        self.db.audit(username, "client_login", "account", "客户端登录成功", ip)
        self.json(200, {
            "accessToken": token,
            "user": {
                "id": str(row["id"]),
                "username": row["username"],
                "displayName": row["display_name"] or row["username"],
                "isAdmin": bool(row["is_admin"]),
                "hasPassword": bool(row["has_password"]),
            },
        })

    def client_register(self):
        data = self.read_json()
        if not isinstance(data, dict):
            self.json(400, {"message": "invalid json"})
            return
        invite_code = str(data.get("inviteCode") or data.get("invite_code") or "").strip().upper()
        username = str(data.get("username") or "").strip()
        password = str(data.get("password") or "")
        display_name = str(
            data.get("displayName") or data.get("display_name") or username
        ).strip()
        if not invite_code:
            self.json(400, {"message": "邀请码不能为空"})
            return
        if not username or len(username) > 64 or any(ch.isspace() for ch in username):
            self.json(400, {"message": "用户名不能为空或包含空格，长度不能超过 64 位"})
            return
        if len(password) < 6 or len(password) > 256:
            self.json(400, {"message": "密码长度需为 6-256 位"})
            return
        if len(display_name) > 64:
            self.json(400, {"message": "显示名称不能超过 64 位"})
            return
        try:
            uid = self.db.register_with_invite(
                invite_code, username, password, display_name or username
            )
        except sqlite3.IntegrityError:
            self.json(409, {"message": "用户名已存在"})
            return
        except ValueError as error:
            self.json(400, {"message": str(error)})
            return
        row = self.db.one("SELECT * FROM users WHERE id=?", (uid,))
        token = self.db.create_token(uid)
        self.db.audit(username, "client_register", "account", "邀请码注册成功", self.client_address[0])
        self.json(200, {
            "accessToken": token,
            "user": {
                "id": str(row["id"]),
                "username": row["username"],
                "displayName": row["display_name"] or row["username"],
                "isAdmin": bool(row["is_admin"]),
                "hasPassword": bool(row["has_password"]),
            },
        })

    def client_verify_invite(self):
        data = self.read_json()
        if not isinstance(data, dict):
            self.json(400, {"message": "invalid json"})
            return
        invite_code = str(data.get("inviteCode") or data.get("invite_code") or "").strip().upper()
        if not invite_code:
            self.json(400, {"message": "邀请码不能为空"})
            return
        try:
            self.db.invite_usable(invite_code)
        except ValueError as error:
            self.json(400, {"message": str(error)})
            return
        self.json(200, {"valid": True})

    def client_devices(self):
        u = self.require_user()
        if not u:
            return
        rows = self.db.q(
            "SELECT * FROM devices WHERE owner=? ORDER BY last_seen DESC",
            (u["username"],),
        )
        now = now_ts()
        items = []
        for d in rows:
            last_seen = int(d.get("last_seen") or 0)
            items.append({
                "id": d["id"],
                "rustdeskId": d["id"],
                "name": d["alias"] or d["hostname"] or d["id"],
                "alias": d.get("alias") or "",
                "hostname": d.get("hostname") or "",
                "username": d.get("username") or "",
                "platform": platform_from_os(d["os"] or "") or d["os"] or "",
                "online": now - last_seen <= ONLINE_WINDOW_SEC,
                "lastSeen": time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(last_seen)) if last_seen else "",
                "owner": d.get("owner") or "",
                "department": d.get("department") or "",
            })
        self.json(200, {"items": items})

    def client_bind_device(self):
        u = self.require_user()
        if not u:
            return
        data = self.read_json()
        if not isinstance(data, dict):
            self.json(400, {"message": "invalid json"})
            return
        did = str(data.get("id") or "").strip()
        if not did:
            self.json(400, {"message": "设备 ID 不能为空"})
            return
        if len(did) > 128:
            self.json(400, {"message": "设备 ID 无效"})
            return
        ip = self.client_address[0]
        self.reconcile_device_uuid(did, str(data.get("uuid") or "").strip(), ip)
        dev = self.db.one("SELECT * FROM devices WHERE id=?", (did,))
        if dev:
            owner = str(dev.get("owner") or "").strip()
            if owner != u["username"]:
                self.db.exec("UPDATE devices SET owner=? WHERE id=?", (u["username"], did))
                action = "client_device_rebind" if owner else "client_device_bind"
                self.db.audit(
                    u["username"], action, "device",
                    f"{owner} -> {u['username']}" if owner else did, ip,
                )
            self.json(200, {"ok": True, "id": did, "owner": u["username"]})
            return
        now = now_ts()
        try:
            self.db.exec(
                "INSERT INTO devices(id,uuid,first_seen,last_seen,last_ip,owner) "
                "VALUES(?,?,?,?,?,?)",
                (did, str(data.get("uuid") or "").strip(), now, now, ip, u["username"]),
            )
            self.db.audit(u["username"], "client_device_bind", "device", did, ip)
        except sqlite3.IntegrityError:
            # Another heartbeat may have inserted the device at the same time.
            again = self.db.one("SELECT * FROM devices WHERE id=?", (did,))
            owner = str((again or {}).get("owner") or "").strip()
            if again and owner != u["username"]:
                self.db.exec("UPDATE devices SET owner=? WHERE id=?", (u["username"], did))
                action = "client_device_rebind" if owner else "client_device_bind"
                self.db.audit(
                    u["username"], action, "device",
                    f"{owner} -> {u['username']}" if owner else did, ip,
                )
        self.json(200, {"ok": True, "id": did, "owner": u["username"]})

    def client_check_device_id(self):
        if not self.require_user():
            return
        data = self.read_json()
        if not isinstance(data, dict):
            self.json(400, {"message": "invalid json"})
            return
        did = str(data.get("id") or "").strip()
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]{5,15}", did):
            self.json(400, {"message": "设备 ID 格式无效"})
            return
        if self.db.one("SELECT id FROM devices WHERE id=?", (did,)):
            self.json(409, {"message": "设备 ID 已存在"})
            return
        self.json(200, {"available": True})

    def client_logout(self):
        token = self.bearer()
        u = self.current_user()
        if token:
            self.db.exec("DELETE FROM tokens WHERE token=?", (token,))
        if u:
            self.db.audit(u["username"], "client_logout", "account", "", self.client_address[0])
        self.empty(200)

    # =====================================================================
    # RustDesk 客户端 API
    # =====================================================================
    def api_login(self):
        data = self.read_json()
        if not isinstance(data, dict):
            return self.json(400, {"error": "invalid json"})
        username = str(data.get("username") or "").strip()
        password = str(data.get("password") or "")
        ip = self.client_address[0]
        row = self.db.one("SELECT * FROM users WHERE username=?", (username,))
        if not row or row["disabled"] or not verify_password(password, row["password_hash"]):
            self.db.audit(username, "login_failed", "account", "", ip)
            return self.json(401, {"error": "用户名或密码错误"})
        token = self.db.create_token(row["id"])
        self.db.ensure_system_records()
        self.db.audit(username, "login", "account", "客户端/网页登录成功", ip)
        self.json(200, {"type": "access_token", "access_token": token,
                        "user": self.db.user_public(row)})

    def api_logout(self):
        token = self.bearer()
        u = self.current_user()
        if token:
            self.db.exec("DELETE FROM tokens WHERE token=?", (token,))
        if u:
            self.db.audit(u["username"], "logout", "account", "", self.client_address[0])
        self.empty(200)

    def api_current_user(self):
        self.read_json()
        u = self.require_user()
        if u:
            self.json(200, self.db.user_public(u))

    def reconcile_device_uuid(self, did: str, uuid: str, ip: str):
        """客户端改 ID 后 uuid 不变：把旧 ID 的设备台账记录迁移到新 ID。"""
        if not uuid:
            return
        if self.db.one("SELECT id FROM devices WHERE id=?", (did,)):
            return
        old = self.db.one("SELECT id FROM devices WHERE uuid=? AND id<>? ORDER BY last_seen DESC LIMIT 1",
                          (uuid, did))
        if not old:
            return
        try:
            self.db.exec("UPDATE devices SET id=? WHERE id=?", (did, old["id"]))
            self.db.exec("UPDATE ab_peers SET id=? WHERE id=?", (did, old["id"]))
            self.db.audit(did, "device_rename", "device", f"{old['id']} -> {did}", ip)
        except Exception:
            pass

    def api_heartbeat(self):
        data = self.read_json()
        if not isinstance(data, dict):
            return self.json(400, {"error": "invalid json"})
        did = str(data.get("id") or "").strip()
        if not did:
            return self.json(400, {"error": "id required"})
        now = now_ts()
        ip = self.client_address[0]
        ver = str(data.get("ver") or "")
        uuid = str(data.get("uuid") or "")
        conns = data.get("conns")
        conn_count = len(conns) if isinstance(conns, list) else 0
        self.reconcile_device_uuid(did, uuid, ip)
        existing = self.db.one("SELECT * FROM devices WHERE id=?", (did,))
        if existing:
            self.db.exec(
                "UPDATE devices SET last_seen=?, last_ip=?, conn_count=?, uuid=COALESCE(NULLIF(?, ''), uuid), "
                "version=COALESCE(NULLIF(?, ''), version) WHERE id=?",
                (now, ip, conn_count, uuid, ver, did),
            )
        else:
            self.db.exec(
                "INSERT INTO devices(id,uuid,version,first_seen,last_seen,last_ip,conn_count) VALUES(?,?,?,?,?,?,?)",
                (did, uuid, ver, now, now, ip, conn_count),
            )
            self.db.audit("system", "device_online", "device", did, ip)

        prev_conn = existing["conn_count"] if existing else 0
        if prev_conn == 0 and conn_count > 0:
            self.db.audit(did, "session_active", "device", f"{conn_count} 个活动连接", ip)
        elif prev_conn > 0 and conn_count == 0:
            self.db.audit(did, "session_end", "device", "活动连接结束", ip)

        resp = {"modified_at": 0}
        s = self.db.resolve_strategy(did)
        if s:
            try:
                opts = json.loads(s["config_options"])
            except Exception:
                opts = {}
            resp = {"modified_at": s["updated_at"],
                    "strategy": {"config_options": opts, "extra": {}}}
        self.json(200, resp)

    def api_sysinfo(self):
        data = self.read_json()
        if not isinstance(data, dict):
            return self.text(200, "")
        did = str(data.get("id") or "").strip()
        if not did:
            return self.text(200, "ID_NOT_FOUND")
        now = now_ts()
        ip = self.client_address[0]
        hostname = str(data.get("hostname") or "")
        username = str(data.get("username") or "")
        os_str = str(data.get("os") or "")
        cpu = str(data.get("cpu") or "")
        mem = str(data.get("memory") or "")
        ver = str(data.get("version") or "")
        self.reconcile_device_uuid(did, str(data.get("uuid") or ""), ip)
        existing = self.db.one("SELECT * FROM devices WHERE id=?", (did,))
        info = {k: v for k, v in data.items() if k not in ("id", "uuid")}
        if existing:
            self.db.exec(
                "UPDATE devices SET hostname=?, username=?, os=?, cpu=?, memory=?, version=?, info_json=?, "
                "last_seen=?, last_ip=? WHERE id=?",
                (hostname, username, os_str, cpu, mem, ver, json.dumps(info, ensure_ascii=False), now, ip, did),
            )
        else:
            self.db.exec(
                "INSERT INTO devices(id,uuid,version,hostname,username,os,cpu,memory,info_json,first_seen,last_seen,last_ip) "
                "VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                (did, str(data.get("uuid") or ""), ver, hostname, username, os_str, cpu, mem,
                 json.dumps(info, ensure_ascii=False), now, now, ip),
            )
            self.db.audit("system", "device_online", "device", did, ip)
        dev = self.db.one("SELECT * FROM devices WHERE id=?", (did,))
        if dev:
            self.db.ensure_ab_peer_from_device(dev)
            self.db.exec("UPDATE ab_peers SET data=json_set(data,'$._device_updated',?) WHERE book_guid=? AND id=?",
                         (now, SHARED_BOOK_GUID, did))
        self.text(200, "SYSINFO_UPDATED")

    def api_users_list(self):
        u = self.require_user()
        if not u:
            return
        rows = self.db.q("SELECT * FROM users WHERE disabled=0 ORDER BY id")
        data = [self.db.user_public(r) for r in rows]
        self.json(200, {"total": len(data), "data": data})

    def api_groups_accessible(self):
        if not self.require_user():
            return
        rows = self.db.q("SELECT name FROM device_groups ORDER BY name COLLATE NOCASE")
        data = [{"name": r["name"]} for r in rows]
        self.json(200, {"total": len(data), "data": data})

    def api_peers_list(self):
        if not self.require_user():
            return
        groups = {g["id"]: g["name"] for g in self.db.q("SELECT id,name FROM device_groups")}
        rows = self.db.q("SELECT * FROM devices ORDER BY last_seen DESC")
        data = []
        for d in rows:
            data.append({
                "id": d["id"],
                "info": {
                    "username": d["username"] or "",
                    "device_name": d["hostname"] or d["alias"] or d["id"],
                    "os": d["os"] or "",
                    "version": d["version"] or "",
                    "platform": platform_from_os(d["os"]),
                },
                "status": 1,
                "user": d["owner"] or "",
                "user_name": d["username"] or "",
                "device_group_name": groups.get(d["group_id"], "") if d["group_id"] else "",
                "note": d["note"] or d["alias"] or "",
            })
        self.json(200, {"total": len(data), "data": data})

    # ---------------- Address Book ----------------
    def ab_user_book(self, guid: str, user):
        """返回可访问的地址簿行；不可访问返回 None（调用方负责 404）。"""
        if not user or not guid:
            return None
        if guid == make_personal_guid(user["id"]):
            b = self.db.one("SELECT * FROM address_books WHERE guid=?", (guid,))
            if not b:
                self.db.exec(
                    "INSERT OR IGNORE INTO address_books(guid,name,owner,note,rule,kind,created_at) VALUES(?,?,?,?,?,?,?)",
                    (guid, "个人地址簿", user["username"], "", 3, "personal", now_ts()),
                )
                b = self.db.one("SELECT * FROM address_books WHERE guid=?", (guid,))
            return b
        b = self.db.one("SELECT * FROM address_books WHERE guid=? AND kind='shared'", (guid,))
        return b

    def route_ab(self, method: str, path: str) -> bool:
        u = self.require_user()
        if not u:
            return True
        ip = self.client_address[0]
        if path == "/api/ab/settings" and method == "POST":
            self.json(200, {"max_peer_one_ab": 500})
            return True
        if path == "/api/ab/personal" and method == "POST":
            guid = make_personal_guid(u["id"])
            self.ab_user_book(guid, u)
            self.json(200, {"guid": guid})
            return True
        if path == "/api/ab/shared/profiles" and method == "POST":
            rows = self.db.q("SELECT * FROM address_books WHERE kind='shared' ORDER BY created_at")
            data = [{"guid": r["guid"], "name": r["name"], "owner": r["owner"], "note": r["note"],
                     "rule": r["rule"], "info": None} for r in rows]
            self.json(200, {"total": len(data), "data": data})
            return True
        if path == "/api/ab/peers" and method == "POST":
            qs = parse_qs(urlparse(self.path).query)
            guid = (qs.get("ab") or [""])[0]
            if not self.ab_user_book(guid, u):
                return self.json(404, {"error": "address book not found"})
            rows = self.db.q("SELECT data FROM ab_peers WHERE book_guid=? ORDER BY id", (guid,))
            data = []
            for r in rows:
                try:
                    data.append(json.loads(r["data"]))
                except Exception:
                    pass
            self.json(200, {"total": len(data), "data": data})
            return True
        m = re.fullmatch(r"/api/ab/peer/add/([^/]+)", path)
        if m and method == "POST":
            self.ab_peer_add(m.group(1), u, ip)
            return True
        m = re.fullmatch(r"/api/ab/peer/update/([^/]+)", path)
        if m and method == "PUT":
            self.ab_peer_update(m.group(1), u, ip)
            return True
        m = re.fullmatch(r"/api/ab/peer/([^/]+)", path)
        if m and method == "DELETE":
            self.ab_peer_delete(m.group(1), u, ip)
            return True
        m = re.fullmatch(r"/api/ab/tags/([^/]+)", path)
        if m and method == "POST":
            guid = m.group(1)
            if not self.ab_user_book(guid, u):
                return self.json(404, {"error": "address book not found"})
            rows = self.db.q("SELECT name,color FROM ab_tags WHERE book_guid=? ORDER BY name COLLATE NOCASE", (guid,))
            self.json(200, [{"name": r["name"], "color": int(r["color"])} for r in rows])
            return True
        m = re.fullmatch(r"/api/ab/tag/add/([^/]+)", path)
        if m and method == "POST":
            guid = m.group(1)
            if not self.ab_user_book(guid, u):
                return self.json(404, {"error": "address book not found"})
            data = self.read_json() or {}
            name = str(data.get("name") or "").strip()
            if name:
                self.db.exec("INSERT OR REPLACE INTO ab_tags(book_guid,name,color) VALUES(?,?,?)",
                             (guid, name, int(data.get("color") or 0)))
            self.empty(200)
            return True
        m = re.fullmatch(r"/api/ab/tag/rename/([^/]+)", path)
        if m and method == "PUT":
            guid = m.group(1)
            if not self.ab_user_book(guid, u):
                return self.json(404, {"error": "address book not found"})
            data = self.read_json() or {}
            old = str(data.get("old") or "")
            new = str(data.get("new") or "")
            if old and new:
                self.db.exec("UPDATE ab_tags SET name=? WHERE book_guid=? AND name=?", (new, guid, old))
                rows = self.db.q("SELECT id,data FROM ab_peers WHERE book_guid=?", (guid,))
                for r in rows:
                    try:
                        d = json.loads(r["data"])
                    except Exception:
                        continue
                    tags = d.get("tags") or []
                    if old in tags:
                        d["tags"] = [new if t == old else t for t in tags]
                        self.db.exec("UPDATE ab_peers SET data=? WHERE book_guid=? AND id=?",
                                     (json.dumps(d, ensure_ascii=False), guid, r["id"]))
            self.empty(200)
            return True
        m = re.fullmatch(r"/api/ab/tag/update/([^/]+)", path)
        if m and method == "PUT":
            guid = m.group(1)
            if not self.ab_user_book(guid, u):
                return self.json(404, {"error": "address book not found"})
            data = self.read_json() or {}
            name = str(data.get("name") or "")
            if name:
                self.db.exec("UPDATE ab_tags SET color=? WHERE book_guid=? AND name=?",
                             (int(data.get("color") or 0), guid, name))
            self.empty(200)
            return True
        m = re.fullmatch(r"/api/ab/tag/([^/]+)", path)
        if m and method == "DELETE":
            guid = m.group(1)
            if not self.ab_user_book(guid, u):
                return self.json(404, {"error": "address book not found"})
            names = self.read_json()
            if isinstance(names, list):
                for n in names:
                    self.db.exec("DELETE FROM ab_tags WHERE book_guid=? AND name=?", (guid, str(n)))
                    rows = self.db.q("SELECT id,data FROM ab_peers WHERE book_guid=?", (guid,))
                    for r in rows:
                        try:
                            d = json.loads(r["data"])
                        except Exception:
                            continue
                        tags = d.get("tags") or []
                        if n in tags:
                            d["tags"] = [t for t in tags if t != n]
                            self.db.exec("UPDATE ab_peers SET data=? WHERE book_guid=? AND id=?",
                                         (json.dumps(d, ensure_ascii=False), guid, r["id"]))
            self.empty(200)
            return True
        # 未专门实现的 AB 子路径：对于共享地址簿管理类接口，返回 404 让客户端走兼容路径
        return False

    def _ab_peer_defaults(self, pid: str) -> dict:
        return {
            "id": pid, "alias": "", "hash": "", "password": "", "username": "", "hostname": "",
            "platform": "", "tags": [], "forceAlwaysRelay": "false", "rdpPort": "", "rdpUsername": "",
            "loginName": "", "device_group_name": "", "note": "", "same_server": True,
        }

    def ab_peer_add(self, guid: str, u, ip: str):
        if not self.ab_user_book(guid, u):
            return self.json(404, {"error": "address book not found"})
        data = self.read_json()
        if not isinstance(data, dict) or not str(data.get("id") or "").strip():
            return self.json(400, {"error": "id required"})
        pid = str(data["id"]).strip()
        row = self.db.one("SELECT data FROM ab_peers WHERE book_guid=? AND id=?", (guid, pid))
        base = self._ab_peer_defaults(pid)
        if row:
            try:
                base = json.loads(row["data"])
            except Exception:
                pass
        base.update({k: v for k, v in data.items() if k in base})
        base["id"] = pid
        # 从设备信息补全（如果还没填）
        dev = self.db.one("SELECT * FROM devices WHERE id=?", (pid,))
        if dev:
            for key, dkey in (("username", "username"), ("hostname", "hostname"), ("platform", None)):
                if not base.get(key):
                    base[key] = (dev.get(dkey) or "") if dkey else platform_from_os(dev.get("os") or "")
        self.db.exec("INSERT OR REPLACE INTO ab_peers(book_guid,id,data) VALUES(?,?,?)",
                     (guid, pid, json.dumps(base, ensure_ascii=False)))
        self.db.audit(u["username"], "ab_peer_add", guid, pid, ip)
        self.empty(200)

    def ab_peer_update(self, guid: str, u, ip: str):
        if not self.ab_user_book(guid, u):
            return self.json(404, {"error": "address book not found"})
        data = self.read_json()
        if not isinstance(data, dict) or not str(data.get("id") or "").strip():
            return self.json(400, {"error": "id required"})
        pid = str(data["id"]).strip()
        row = self.db.one("SELECT data FROM ab_peers WHERE book_guid=? AND id=?", (guid, pid))
        base = self._ab_peer_defaults(pid)
        if row:
            try:
                base = json.loads(row["data"])
            except Exception:
                pass
        allowed = ("alias", "hash", "password", "username", "hostname", "platform", "tags",
                   "forceAlwaysRelay", "rdpPort", "rdpUsername", "loginName", "device_group_name", "note")
        for k in allowed:
            if k in data:
                base[k] = data[k]
        base["id"] = pid
        self.db.exec("INSERT OR REPLACE INTO ab_peers(book_guid,id,data) VALUES(?,?,?)",
                     (guid, pid, json.dumps(base, ensure_ascii=False)))
        if set(data.keys()) - {"id", "hash", "password", "tags"}:
            self.db.audit(u["username"], "ab_peer_update", guid, pid, ip)
        self.empty(200)

    def ab_peer_delete(self, guid: str, u, ip: str):
        if not self.ab_user_book(guid, u):
            return self.json(404, {"error": "address book not found"})
        ids = self.read_json()
        if isinstance(ids, list):
            for pid in ids:
                self.db.exec("DELETE FROM ab_peers WHERE book_guid=? AND id=?", (guid, str(pid)))
            self.db.audit(u["username"], "ab_peer_delete", guid, ",".join(str(x) for x in ids), ip)
        self.empty(200)

    # =====================================================================
    # 管理后台 API
    # =====================================================================
    def poll_hbbs_events(self):
        """读取 hbbs 追加到 hbbs-events.jsonl 的事件并写入审计表。"""
        path = os.environ.get("RD_ADMIN_AUDIT_FILE") or "/var/lib/rustdesk-admin/hbbs-events.jsonl"
        try:
            size = os.path.getsize(path)
        except OSError:
            return
        offset = getattr(self.server, "hbbs_offset", 0)
        if size < offset:
            offset = 0
        if size == offset:
            return
        try:
            with open(path, "r", encoding="utf-8", errors="replace") as f:
                f.seek(offset)
                data = f.read()
                new_offset = f.tell()
            for line in data.splitlines():
                try:
                    ev = json.loads(line)
                except Exception:
                    continue
                typ = ev.get("event")
                src = str(ev.get("source") or "")
                target = str(ev.get("target") or "")
                detail = str(ev.get("detail") or "")
                if typ == "punch_hole_request":
                    self.db.audit(src, "connect_request", target, "来源 IP 请求连接目标设备（目标内网 IP " + detail + "）", src)
                elif typ == "id_change":
                    self.db.audit(src, "device_rename", target, detail, src)
            self.server.hbbs_offset = new_offset
        except Exception:
            traceback.print_exc()

    def admin_summary(self):
        if not self.require_admin():
            return
        now = now_ts()
        online = self.db.one("SELECT COUNT(*) n FROM devices WHERE last_seen >= ?", (now - ONLINE_WINDOW_SEC,))["n"]
        counts = {t: self.db.one(f"SELECT COUNT(*) n FROM {t}")["n"]
                  for t in ("devices", "device_groups", "strategies", "users")}
        audit = self.db.q("SELECT * FROM audit ORDER BY id DESC LIMIT 12")
        self.json(200, {"devices": counts["devices"], "online": online,
                        "groups": counts["device_groups"], "strategies": counts["strategies"],
                        "users": counts["users"], "now": now,
                        "online_window": ONLINE_WINDOW_SEC, "recent_audit": audit})

    def admin_devices(self):
        if not self.require_admin():
            return
        groups = {g["id"]: g for g in self.db.q("SELECT * FROM device_groups")}
        rows = self.db.q("SELECT * FROM devices ORDER BY last_seen DESC")
        data = [self.db.device_view(d, groups) for d in rows]
        self.json(200, {"devices": data, "now": now_ts(), "online_window": ONLINE_WINDOW_SEC})

    def admin_device_patch(self, did: str):
        u = self.require_admin()
        if not u:
            return
        dev = self.db.one("SELECT * FROM devices WHERE id=?", (did,))
        if not dev:
            return self.json(404, {"error": "device not found"})
        data = self.read_json()
        if not isinstance(data, dict):
            return self.json(400, {"error": "invalid json"})
        allowed = ("alias", "note", "owner", "department", "location")
        sets, args = [], []
        for k in allowed:
            if k in data:
                sets.append(f"{k}=?")
                args.append(str(data[k] or "")[:1000])
        for k in ("group_id", "strategy_id"):
            if k in data:
                val = data[k]
                if val in ("", None, 0, "0"):
                    val = None
                elif k == "group_id":
                    try:
                        val = int(val)
                    except Exception:
                        return self.json(400, {"error": "invalid group_id"})
                    if not self.db.one("SELECT id FROM device_groups WHERE id=?", (val,)):
                        return self.json(400, {"error": "group not found"})
                else:
                    try:
                        val = int(val)
                    except Exception:
                        return self.json(400, {"error": "invalid strategy_id"})
                    if not self.db.one("SELECT id FROM strategies WHERE id=?", (val,)):
                        return self.json(400, {"error": "strategy not found"})
                sets.append(f"{k}=?")
                args.append(val)
        if sets:
            args.append(did)
            self.db.exec(f"UPDATE devices SET {','.join(sets)} WHERE id=?", args)
            self.db.audit(u["username"], "device_update", did, ", ".join(sorted(str(k) for k in data.keys())),
                          self.client_address[0])
        # 同步 alias/hostname/username 到共享地址簿（只更新这几个）
        dev2 = self.db.one("SELECT * FROM devices WHERE id=?", (did,))
        if dev2:
            self.db.ensure_ab_peer_from_device(dev2)
            row = self.db.one("SELECT data FROM ab_peers WHERE book_guid=? AND id=?", (SHARED_BOOK_GUID, did))
            if row:
                try:
                    d = json.loads(row["data"])
                    if "alias" in data:
                        d["alias"] = str(data["alias"] or "")
                    if "note" in data:
                        d["note"] = str(data["note"] or "")
                    d["hostname"] = dev2["hostname"] or d.get("hostname", "")
                    d["username"] = dev2["username"] or d.get("username", "")
                    d["platform"] = platform_from_os(dev2["os"]) or d.get("platform", "")
                    d["tags"] = d.get("tags") or []
                    self.db.exec("UPDATE ab_peers SET data=? WHERE book_guid=? AND id=?",
                                 (json.dumps(d, ensure_ascii=False), SHARED_BOOK_GUID, did))
                except Exception:
                    pass
        self.json(200, {"ok": True})

    def admin_groups_list(self):
        if not self.require_admin():
            return
        rows = self.db.q("SELECT g.*, (SELECT COUNT(*) FROM devices d WHERE d.group_id=g.id) AS device_count "
                         "FROM device_groups g ORDER BY g.name COLLATE NOCASE")
        self.json(200, {"groups": rows})

    def admin_group_create(self):
        u = self.require_admin()
        if not u:
            return
        data = self.read_json() or {}
        name = str(data.get("name") or "").strip()
        if not name:
            return self.json(400, {"error": "name required"})
        try:
            cur = self.db.exec("INSERT INTO device_groups(name,note,strategy_id,created_at) VALUES(?,?,?,?)",
                               (name, str(data.get("note") or ""), data.get("strategy_id") or None, now_ts()))
        except sqlite3.IntegrityError:
            return self.json(400, {"error": "分组已存在"})
        self.db.audit(u["username"], "group_create", name, "", self.client_address[0])
        self.json(200, {"ok": True, "id": cur.lastrowid})

    def admin_group_patch(self, gid: int):
        u = self.require_admin()
        if not u:
            return
        g = self.db.one("SELECT * FROM device_groups WHERE id=?", (gid,))
        if not g:
            return self.json(404, {"error": "group not found"})
        data = self.read_json() or {}
        sets, args = [], []
        if "name" in data:
            name = str(data["name"] or "").strip()
            if not name:
                return self.json(400, {"error": "name required"})
            sets.append("name=?")
            args.append(name)
        if "note" in data:
            sets.append("note=?")
            args.append(str(data["note"] or ""))
        if "strategy_id" in data:
            sid = data["strategy_id"]
            if sid in ("", None, 0, "0"):
                sid = None
            else:
                try:
                    sid = int(sid)
                except Exception:
                    return self.json(400, {"error": "invalid strategy_id"})
                if not self.db.one("SELECT id FROM strategies WHERE id=?", (sid,)):
                    return self.json(400, {"error": "strategy not found"})
            sets.append("strategy_id=?")
            args.append(sid)
        if sets:
            args.append(gid)
            try:
                self.db.exec(f"UPDATE device_groups SET {','.join(sets)} WHERE id=?", args)
            except sqlite3.IntegrityError:
                return self.json(400, {"error": "分组名已存在"})
            self.db.audit(u["username"], "group_update", g["name"], ", ".join(data.keys()), self.client_address[0])
        self.json(200, {"ok": True})

    def admin_group_delete(self, gid: int):
        u = self.require_admin()
        if not u:
            return
        g = self.db.one("SELECT * FROM device_groups WHERE id=?", (gid,))
        if not g:
            return self.json(404, {"error": "group not found"})
        self.db.exec("UPDATE devices SET group_id=NULL WHERE group_id=?", (gid,))
        self.db.exec("DELETE FROM device_groups WHERE id=?", (gid,))
        self.db.audit(u["username"], "group_delete", g["name"], "", self.client_address[0])
        self.json(200, {"ok": True})

    # ---- strategies ----
    def admin_strategies_list(self):
        if not self.require_admin():
            return
        rows = self.db.q("SELECT * FROM strategies ORDER BY id")
        for r in rows:
            try:
                r["config_options"] = json.loads(r["config_options"])
            except Exception:
                r["config_options"] = {}
            r["config_options"] = r["config_options"]
        self.json(200, {"strategies": rows})

    def _validate_config_options(self, obj):
        if not isinstance(obj, dict):
            return None
        out = {}
        for k, v in obj.items():
            k = str(k).strip()
            if not k or len(k) > 100:
                continue
            out[k] = str(v)
        return out

    def admin_strategy_create(self):
        u = self.require_admin()
        if not u:
            return
        data = self.read_json() or {}
        name = str(data.get("name") or "").strip()
        if not name:
            return self.json(400, {"error": "name required"})
        opts = self._validate_config_options(data.get("config_options", {}))
        if opts is None:
            return self.json(400, {"error": "config_options must be an object"})
        now = now_ts()
        is_default = 1 if data.get("is_default") else 0
        try:
            if is_default:
                self.db.exec("UPDATE strategies SET is_default=0")
            cur = self.db.exec(
                "INSERT INTO strategies(name,description,config_options,is_default,updated_at) VALUES(?,?,?,?,?)",
                (name, str(data.get("description") or ""), json.dumps(opts, ensure_ascii=False), is_default, now))
        except sqlite3.IntegrityError:
            return self.json(400, {"error": "策略名已存在"})
        self.db.audit(u["username"], "strategy_create", name, json.dumps(opts, ensure_ascii=False), self.client_address[0])
        self.json(200, {"ok": True, "id": cur.lastrowid})

    def admin_strategy_patch(self, sid: int):
        u = self.require_admin()
        if not u:
            return
        s = self.db.one("SELECT * FROM strategies WHERE id=?", (sid,))
        if not s:
            return self.json(404, {"error": "strategy not found"})
        data = self.read_json() or {}
        sets, args = [], []
        if "name" in data:
            name = str(data["name"] or "").strip()
            if not name:
                return self.json(400, {"error": "name required"})
            sets.append("name=?")
            args.append(name)
        if "description" in data:
            sets.append("description=?")
            args.append(str(data["description"] or ""))
        if "config_options" in data:
            opts = self._validate_config_options(data["config_options"])
            if opts is None:
                return self.json(400, {"error": "config_options must be an object"})
            sets.append("config_options=?")
            args.append(json.dumps(opts, ensure_ascii=False))
        if "is_default" in data:
            if data["is_default"]:
                self.db.exec("UPDATE strategies SET is_default=0")
            sets.append("is_default=?")
            args.append(1 if data["is_default"] else 0)
        sets.append("updated_at=?")
        args.append(now_ts())
        args.append(sid)
        try:
            self.db.exec(f"UPDATE strategies SET {','.join(sets)} WHERE id=?", args)
        except sqlite3.IntegrityError:
            return self.json(400, {"error": "策略名已存在"})
        self.db.audit(u["username"], "strategy_update", s["name"], ", ".join(data.keys()), self.client_address[0])
        self.json(200, {"ok": True})

    def admin_strategy_delete(self, sid: int):
        u = self.require_admin()
        if not u:
            return
        s = self.db.one("SELECT * FROM strategies WHERE id=?", (sid,))
        if not s:
            return self.json(404, {"error": "strategy not found"})
        self.db.exec("UPDATE devices SET strategy_id=NULL WHERE strategy_id=?", (sid,))
        self.db.exec("UPDATE device_groups SET strategy_id=NULL WHERE strategy_id=?", (sid,))
        self.db.exec("DELETE FROM strategies WHERE id=?", (sid,))
        self.db.audit(u["username"], "strategy_delete", s["name"], "", self.client_address[0])
        self.json(200, {"ok": True})

    # ---- audit ----
    def admin_audit(self):
        if not self.require_admin():
            return
        q = parse_qs(urlparse(self.path).query)
        try:
            limit = int((q.get("limit") or ["200"])[0])
        except Exception:
            limit = 200
        limit = max(1, min(limit, 2000))
        keyword = ((q.get("q") or [""])[0]).strip()
        if keyword:
            like = "%" + keyword + "%"
            rows = self.db.q("SELECT * FROM audit WHERE actor LIKE ? OR action LIKE ? OR target LIKE ? OR detail LIKE ? "
                             "ORDER BY id DESC LIMIT ?", (like, like, like, like, limit))
        else:
            rows = self.db.q("SELECT * FROM audit ORDER BY id DESC LIMIT ?", (limit,))
        self.json(200, {"audit": rows})

    # ---- client packages ----
    def _client_package_rows(self, platform: str = "windows"):
        return self.db.q(
            "SELECT * FROM client_package_versions WHERE platform=? "
            "ORDER BY uploaded_at DESC, id DESC",
            (platform,),
        )

    def _client_package_row(self, platform: str = "windows"):
        rows = self._client_package_rows(platform)
        return rows[0] if rows else None

    def _client_package_view(self, row, latest: bool = False):
        if not row:
            return None
        platform = row["platform"]
        if latest:
            download_path = "/download/client" if platform == "windows" \
                else "/download/client/" + platform
        else:
            download_path = "/download/client/version/" + str(row["id"])
        return {
            "id": row["id"],
            "platform": platform,
            "filename": row["filename"],
            "version": row["version"],
            "buildDate": row["build_date"],
            "size": row["size"],
            "sha256": row["sha256"],
            "uploadedAt": row["uploaded_at"],
            "uploadedBy": row["uploaded_by"],
            "releaseNotes": row["release_notes"] or "",
            "notifiedAt": row["notified_at"],
            "downloadPath": download_path,
        }

    def _client_package_payload(self):
        packages = {}
        history = {}
        for p in CLIENT_PLATFORMS:
            rows = self._client_package_rows(p)
            packages[p] = self._client_package_view(rows[0], latest=True) if rows else None
            history[p] = [
                self._client_package_view(row)
                for row in rows[1:]
            ] if rows else []
        return {"packages": packages, "history": history}

    def admin_client_package_get(self):
        if not self.require_admin():
            return
        self.json(200, {"package": self._client_package_view(
            self._client_package_row(), latest=True)})

    def admin_client_packages_get(self):
        if not self.require_admin():
            return
        self.json(200, self._client_package_payload())

    def admin_client_package_delete(self, platform: str, version_id: int):
        u = self.require_admin()
        if not u:
            return
        row = self.db.one(
            "SELECT * FROM client_package_versions WHERE id=? AND platform=?",
            (version_id, platform),
        )
        if not row:
            return self.json(404, {"error": "客户端历史版本不存在"})
        latest = self._client_package_row(platform)
        if latest and latest["id"] == row["id"]:
            return self.json(409, {"error": "当前最新版本不能删除，请先上传新版本"})
        cur = self.db.exec(
            "DELETE FROM client_package_versions WHERE id=?", (row["id"],)
        )
        if cur.rowcount == 0:
            return self.json(404, {"error": "客户端历史版本不存在"})
        refs = self.db.one(
            "SELECT COUNT(*) AS n FROM client_package_versions WHERE stored_name=?",
            (row["stored_name"],),
        )
        file_deleted = False
        if not refs or refs["n"] == 0:
            target = self.server.download_dir / row["stored_name"]
            try:
                if target.is_file():
                    target.unlink()
                    file_deleted = True
            except OSError:
                traceback.print_exc()
        self.db.audit(
            u["username"], "client_package_delete", row["filename"],
            "%s · %s · %d bytes" % (platform, row["version"] or "-", row["size"]),
            self.client_address[0],
        )
        self.json(200, {"ok": True, "deletedId": row["id"],
                        "fileDeleted": file_deleted})

    def admin_client_package_notes(self, platform: str, version_id: int):
        u = self.require_admin()
        if not u:
            return
        row = self.db.one(
            "SELECT * FROM client_package_versions WHERE id=? AND platform=?",
            (version_id, platform),
        )
        if not row:
            return self.json(404, {"error": "客户端版本不存在"})
        data = self.read_json()
        if not isinstance(data, dict):
            return self.json(400, {"error": "invalid json"})
        notes = str(data.get("releaseNotes") or "").strip()
        if len(notes) > 4000:
            return self.json(400, {"error": "更新说明不能超过 4000 字"})
        self.db.exec(
            "UPDATE client_package_versions SET release_notes=? WHERE id=?",
            (notes, row["id"]),
        )
        self.db.audit(
            u["username"], "client_package_notes", row["filename"],
            "%s · %s" % (platform, row["version"]), self.client_address[0],
        )
        self.json(200, {"ok": True, "releaseNotes": notes})

    def _send_client_package_notification(self, platform: str, row, actor: str):
        notes = (row["release_notes"] or "").strip()
        if not notes:
            return 400, {"ok": False, "error": "请先填写并保存更新说明"}
        config = dingtalk_robot_config()
        if not config:
            return 503, {"ok": False, "error": "钉钉群机器人尚未配置"}
        api_server = str(
            self.client_bootstrap_config().get("apiServer") or ""
        ).rstrip("/")
        if not api_server:
            return 500, {"ok": False, "error": "客户端下载地址未配置"}
        download_url = (
            api_server + "/download/client"
            if platform == "windows"
            else api_server + "/download/client/" + platform
        )
        title = "WangDesk 客户端更新 v%s" % row["version"]
        parts = ["### %s" % title, "", "**构建日期：** %s" % (row["build_date"] or "-"), ""]
        parts += [notes, "", "[点击下载最新版](%s)" % download_url]
        text = "\n".join(parts)
        try:
            dingtalk_send_group_markdown(config, title, text)
        except DingTalkError as exc:
            traceback.print_exc()
            return 502, {"ok": False, "error": "钉钉群通知发送失败：%s" % exc}
        notified_at = now_ts()
        self.db.exec(
            "UPDATE client_package_versions SET notified_at=? WHERE id=?",
            (notified_at, row["id"]),
        )
        self.db.audit(
            actor, "client_package_notify", row["filename"],
            "%s · %s" % (platform, row["version"]), self.client_address[0],
        )
        return 200, {"ok": True, "notifiedAt": notified_at}

    def admin_client_package_notify(self, platform: str, version_id: int):
        u = self.require_admin()
        if not u:
            return
        row = self.db.one(
            "SELECT * FROM client_package_versions WHERE id=? AND platform=?",
            (version_id, platform),
        )
        if not row:
            return self.json(404, {"error": "客户端版本不存在"})
        latest = self._client_package_row(platform)
        if not latest or latest["id"] != row["id"]:
            return self.json(409, {"error": "只能发送当前最新版本的更新通知"})
        status, payload = self._send_client_package_notification(
            platform, row, u["username"]
        )
        self.json(status, payload)

    def admin_client_package_upload(self, platform: str = "windows"):
        u = self.require_admin()
        if not u:
            return
        if platform not in CLIENT_PLATFORMS:
            return self.json(404, {"error": "client platform not found"})
        try:
            n = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            n = 0
        if n <= 0:
            return self.json(400, {"error": "请选择客户端安装包"})
        if n > MAX_CLIENT_PACKAGE:
            return self.json(413, {"error": "客户端安装包不能超过 256 MB"})
        body = self.rfile.read(n)
        if len(body) != n:
            return self.json(400, {"error": "上传内容不完整"})
        if platform == "windows":
            try:
                with zipfile.ZipFile(io.BytesIO(body)) as zf:
                    names = [name.rsplit("/", 1)[-1].lower() for name in zf.namelist()]
            except zipfile.BadZipFile:
                return self.json(400, {"error": "请上传有效的 zip 文件"})
            if "rustdesk.exe" not in names:
                return self.json(400, {"error": "压缩包里没有找到 rustdesk.exe"})
        if platform == "android":
            try:
                with zipfile.ZipFile(io.BytesIO(body)) as zf:
                    names = zf.namelist()
            except zipfile.BadZipFile:
                return self.json(400, {"error": "请上传有效的 APK 文件"})
            if "AndroidManifest.xml" not in names:
                return self.json(400, {"error": "APK 压缩包里没有找到 AndroidManifest.xml"})

        default_name = {
            "windows": "rustdesk-windows.zip",
            "macos": "rustdesk-macos.dmg",
            "android": "WangDesk-android.apk",
        }[platform]
        filename = unquote(self.headers.get("X-Package-Filename") or default_name)
        filename = filename.replace("\\", "/").rsplit("/", 1)[-1].strip()[:200]
        if not filename:
            filename = default_name
        if platform == "windows" and not filename.lower().endswith(".zip"):
            filename += ".zip"
        if platform == "macos" and not filename.lower().endswith(".dmg"):
            return self.json(400, {"error": "请上传 macOS 客户端 .dmg 文件"})
        if platform == "android" and not filename.lower().endswith(".apk"):
            return self.json(400, {"error": "请上传 Android 客户端 .apk 文件"})
        version = unquote(self.headers.get("X-Package-Version") or "").strip()[:64]
        build_date = unquote(self.headers.get("X-Package-Build-Date") or "").strip()[:32]
        if not version:
            return self.json(400, {"error": "请填写版本号"})
        notes_header = unquote(self.headers.get("X-Package-Release-Notes") or "").strip()
        if len(notes_header) > 4000 or len(quote(notes_header)) > 6000:
            return self.json(400, {"error": "更新说明过长（不能超过 4000 字，编码后不能超过 6000 字符），请精简后再上传"})

        self.server.download_dir.mkdir(parents=True, exist_ok=True)
        digest = hashlib.sha256(body).hexdigest()
        ext = {"windows": ".zip", "macos": ".dmg", "android": ".apk"}[platform]
        stored_name = "%s-%s%s" % (platform, digest[:16], ext)
        target = self.server.download_dir / stored_name
        tmp = target.with_name(stored_name + ".uploading")
        try:
            with open(tmp, "wb") as fh:
                fh.write(body)
                fh.flush()
                os.fsync(fh.fileno())
            os.replace(tmp, target)
        finally:
            try:
                if tmp.exists():
                    tmp.unlink()
            except OSError:
                pass

        uploaded_at = now_ts()
        existing = self.db.one(
            "SELECT id, release_notes FROM client_package_versions WHERE platform=? AND version=?",
            (platform, version),
        )
        notes = notes_header
        if not notes and existing:
            notes = (existing["release_notes"] or "").strip()
        if not notes:
            platform_label = {"windows": "Windows", "macos": "macOS", "android": "Android"}[platform]
            notes = "本次发布 WangDesk %s 客户端 v%s。" % (platform_label, version)
        if existing:
            row_id = existing["id"]
            self.db.exec(
                "UPDATE client_package_versions SET filename=?, stored_name=?, "
                "build_date=?, size=?, sha256=?, uploaded_at=?, uploaded_by=?, "
                "release_notes=?, notified_at=0 WHERE id=?",
                (filename, stored_name, build_date, n, digest, uploaded_at,
                 u["username"], notes, existing["id"]),
            )
        else:
            inserted = self.db.exec(
                "INSERT INTO client_package_versions"
                "(platform,filename,stored_name,version,build_date,size,sha256,uploaded_at,uploaded_by,release_notes) "
                "VALUES(?,?,?,?,?,?,?,?,?,?)",
                (platform, filename, stored_name, version, build_date, n, digest,
                 uploaded_at, u["username"], notes),
            )
            row_id = inserted.lastrowid
        self.db.audit(
            u["username"], "client_package_upload", filename,
            "%s · %s · %d bytes" % (platform, version or "-", n), self.client_address[0],
        )
        row = self.db.one("SELECT * FROM client_package_versions WHERE id=?", (row_id,))
        latest = self._client_package_row(platform)
        if latest and latest["id"] == row_id:
            try:
                status, payload = self._send_client_package_notification(
                    platform, row, u["username"]
                )
            except Exception:
                traceback.print_exc()
                status, payload = 500, {
                    "ok": False,
                    "error": "自动发送钉钉群通知失败，请稍后手动发送",
                }
        else:
            status, payload = 409, {
                "ok": False,
                "error": "该版本已被更新的上传取代，未发送钉钉通知",
            }
        if status == 200:
            row = self.db.one("SELECT * FROM client_package_versions WHERE id=?", (row_id,))
        self.json(200, {"package": self._client_package_view(
            row, latest=latest is not None and latest["id"] == row_id),
            "notification": {
                "sent": status == 200,
                "notifiedAt": payload.get("notifiedAt", 0) if status == 200 else 0,
                "error": None if status == 200 else payload.get("error", ""),
            }})

    def download_client_package(self, platform: str = "windows"):
        row = self._client_package_row(platform)
        if not row:
            label = {"windows": "Windows", "macos": "macOS", "android": "Android"}[platform]
            return self.json(404, {"error": label + " 客户端安装包尚未上传"})
        self._send_client_package(row)

    def download_client_package_version(self, version_id: int):
        row = self.db.one(
            "SELECT * FROM client_package_versions WHERE id=?", (version_id,)
        )
        if not row:
            return self.json(404, {"error": "客户端历史版本不存在"})
        self._send_client_package(row)

    def _send_client_package(self, row):
        target = self.server.download_dir / row["stored_name"]
        if not target.is_file():
            return self.json(404, {"error": "客户端安装包文件不存在"})
        try:
            size = target.stat().st_size
            fh = target.open("rb")
        except OSError:
            return self.json(404, {"error": "客户端安装包文件不存在"})
        ascii_name = re.sub(r"[^A-Za-z0-9._-]", "_", row["filename"]) or "rustdesk-client"
        disposition = (
            'attachment; filename="%s"; filename*=UTF-8\'\'%s'
            % (ascii_name, quote(row["filename"]))
        )
        self.send_response(200)
        content_type = {
            "windows": "application/zip",
            "macos": "application/x-apple-diskimage",
            "android": "application/vnd.android.package-archive",
        }[row["platform"]]
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(size))
        self.send_header("Content-Disposition", disposition)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            while True:
                chunk = fh.read(1024 * 1024)
                if not chunk:
                    break
                self.wfile.write(chunk)
        finally:
            fh.close()

    # ---- users ----
    def admin_users_list(self):
        if not self.require_admin():
            return
        rows = self.db.q("SELECT id,username,display_name,is_admin,disabled,created_at FROM users ORDER BY id")
        self.json(200, {"users": rows})

    def admin_user_create(self):
        u = self.require_admin()
        if not u:
            return
        data = self.read_json() or {}
        username = str(data.get("username") or "").strip()
        password = str(data.get("password") or "")
        try:
            uid = self.db.create_user(username, password, str(data.get("display_name") or ""), bool(data.get("is_admin")))
        except ValueError as e:
            return self.json(400, {"error": str(e)})
        except sqlite3.IntegrityError:
            return self.json(400, {"error": "用户名已存在"})
        self.db.audit(u["username"], "user_create", username, "admin" if data.get("is_admin") else "user", self.client_address[0])
        self.json(200, {"ok": True, "id": uid})

    def admin_user_patch(self, uid: int):
        u = self.require_admin()
        if not u:
            return
        target = self.db.one("SELECT * FROM users WHERE id=?", (uid,))
        if not target:
            return self.json(404, {"error": "user not found"})
        data = self.read_json() or {}
        sets, args = [], []
        if "display_name" in data:
            sets.append("display_name=?")
            args.append(str(data["display_name"] or ""))
        if "is_admin" in data:
            sets.append("is_admin=?")
            args.append(1 if data["is_admin"] else 0)
        if "disabled" in data:
            sets.append("disabled=?")
            args.append(1 if data["disabled"] else 0)
        if "password" in data and str(data["password"]):
            if len(str(data["password"])) < 6:
                return self.json(400, {"error": "password must be at least 6 characters"})
            sets.append("password_hash=?")
            args.append(hash_password(str(data["password"])))
            self.db.exec("DELETE FROM tokens WHERE user_id=?", (uid,))
        if not sets:
            return self.json(200, {"ok": True})
        args.append(uid)
        self.db.exec(f"UPDATE users SET {','.join(sets)} WHERE id=?", args)
        self.db.audit(u["username"], "user_update", target["username"], ",".join(data.keys()), self.client_address[0])
        self.json(200, {"ok": True})

    def admin_user_delete(self, uid: int):
        u = self.require_admin()
        if not u:
            return
        target = self.db.one("SELECT * FROM users WHERE id=?", (uid,))
        if not target:
            return self.json(404, {"error": "user not found"})
        if target["username"] == u["username"]:
            return self.json(400, {"error": "不能删除自己"})
        self.db.exec("UPDATE users SET disabled=1 WHERE id=?", (uid,))
        self.db.exec("DELETE FROM tokens WHERE user_id=?", (uid,))
        self.db.audit(u["username"], "user_disable", target["username"], "", self.client_address[0])
        self.json(200, {"ok": True})

    # ---- invites ----
    def admin_invites_list(self):
        if not self.require_admin():
            return
        rows = self.db.q("SELECT * FROM invites ORDER BY id DESC")
        now = now_ts()
        self.json(200, {"invites": [self.db.invite_view(row, now) for row in rows]})

    def admin_invite_create(self):
        u = self.require_admin()
        if not u:
            return
        data = self.read_json()
        if data is None:
            data = {}
        if not isinstance(data, dict):
            return self.json(400, {"error": "invalid json"})
        try:
            max_uses = int(data.get("max_uses", 0) or 0)
            expires_days = int(data.get("expires_days", 7) or 0)
        except (TypeError, ValueError):
            return self.json(400, {"error": "无效的邀请码设置"})
        if max_uses < 0 or max_uses > 100000:
            return self.json(400, {"error": "最大使用次数必须为 0-100000"})
        if expires_days < 0 or expires_days > 3650:
            return self.json(400, {"error": "有效天数必须为 0-3650"})
        inv = self.db.create_invite(max_uses, expires_days, u["username"])
        self.db.audit(
            u["username"],
            "invite_create",
            inv["code"],
            f"max_uses={max_uses}, expires_days={expires_days}",
            self.client_address[0],
        )
        self.json(200, {"ok": True, "invite": self.db.invite_view(inv)})

    def admin_invite_patch(self, invite_id: int):
        u = self.require_admin()
        if not u:
            return
        inv = self.db.one("SELECT * FROM invites WHERE id=?", (invite_id,))
        if not inv:
            return self.json(404, {"error": "invite not found"})
        data = self.read_json()
        if not isinstance(data, dict):
            return self.json(400, {"error": "invalid json"})
        if "revoked" in data:
            self.db.exec(
                "UPDATE invites SET revoked=? WHERE id=?",
                (1 if data["revoked"] else 0, invite_id),
            )
            self.db.audit(
                u["username"],
                "invite_update",
                inv["code"],
                "revoked" if data["revoked"] else "enabled",
                self.client_address[0],
            )
        self.json(200, {"ok": True, "invite": self.db.invite_view(
            self.db.one("SELECT * FROM invites WHERE id=?", (invite_id,))
        )})

    def admin_books_list(self):
        if not self.require_admin():
            return
        books = self.db.q("SELECT b.*, (SELECT COUNT(*) FROM ab_peers p WHERE p.book_guid=b.guid) AS peer_count "
                          "FROM address_books b ORDER BY b.created_at")
        for b in books:
            if b["guid"] == SHARED_BOOK_GUID:
                rows = self.db.q("SELECT data FROM ab_peers WHERE book_guid=? ORDER BY id", (b["guid"],))
                peers = []
                for r in rows:
                    try:
                        d = json.loads(r["data"])
                        peers.append({k: d.get(k) for k in ("id", "alias", "hostname", "username", "platform", "note", "tags")})
                    except Exception:
                        pass
                b["peers"] = peers
        self.json(200, {"books": books})


class AdminServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, addr, handler, db: Database, static_dir: str,
                 download_dir: str | None = None):
        self.db = db
        self.static_dir = static_dir
        self.download_dir = Path(download_dir) if download_dir else (
            Path(db.path).resolve().parent / "client-downloads"
        )
        try:
            self.hbbs_offset = os.path.getsize(os.environ.get("RD_ADMIN_AUDIT_FILE")
                                               or "/var/lib/rustdesk-admin/hbbs-events.jsonl")
        except OSError:
            self.hbbs_offset = 0
        super().__init__(addr, handler)


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def cmd_run(args):
    db = Database(args.db)
    static_dir = args.static or str(Path(__file__).resolve().parent / "static")
    srv = AdminServer(
        (args.host, args.port), Handler, db, static_dir, args.download_dir or None
    )
    scheme = "http"
    if args.tls_cert or args.tls_key:
        if not (args.tls_cert and args.tls_key):
            print("--tls-cert and --tls-key must be provided together", file=sys.stderr)
            return 2
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.minimum_version = ssl.TLSVersion.TLSv1_2
        context.load_cert_chain(args.tls_cert, args.tls_key)
        srv.socket = context.wrap_socket(srv.socket, server_side=True)
        scheme = "https"
    print(f"RustDesk admin server listening on {scheme}://{args.host}:{args.port}  db={args.db}", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        srv.server_close()
        db.conn.close()


def cmd_adduser(args):
    db = Database(args.db)
    try:
        uid = db.create_user(args.username, args.password, args.display_name or "", args.admin)
    except sqlite3.IntegrityError:
        print("user already exists", file=sys.stderr)
        return 1
    print(f"user created: {args.username} (id={uid}, admin={args.admin})")
    return 0


def cmd_setpassword(args):
    db = Database(args.db)
    row = db.one("SELECT id FROM users WHERE username=?", (args.username,))
    if not row:
        print("user not found", file=sys.stderr)
        return 1
    db.exec("UPDATE users SET password_hash=? WHERE id=?", (hash_password(args.password), row["id"]))
    db.exec("DELETE FROM tokens WHERE user_id=?", (row["id"],))
    print("password updated")
    return 0


def main(argv=None):
    load_env_file(Path(__file__).resolve().parent / "admin.env")
    p = argparse.ArgumentParser(description="RustDesk OSS admin server")
    sub = p.add_subparsers(dest="cmd")
    r = sub.add_parser("run")
    r.add_argument("--host", default="0.0.0.0")
    r.add_argument("--port", type=int, default=21114)
    r.add_argument("--db", default=str(Path(__file__).resolve().parent / "data" / "admin.sqlite3"))
    r.add_argument("--static", default=None)
    r.add_argument("--download-dir", default=None)
    r.add_argument("--tls-cert", default=os.environ.get("RD_ADMIN_TLS_CERT", ""))
    r.add_argument("--tls-key", default=os.environ.get("RD_ADMIN_TLS_KEY", ""))
    r.set_defaults(func=cmd_run)

    a = sub.add_parser("adduser")
    a.add_argument("username")
    a.add_argument("password")
    a.add_argument("--display-name", default="")
    a.add_argument("--admin", action="store_true")
    a.add_argument("--db", default=str(Path(__file__).resolve().parent / "data" / "admin.sqlite3"))
    a.set_defaults(func=cmd_adduser)

    s = sub.add_parser("setpassword")
    s.add_argument("username")
    s.add_argument("password")
    s.add_argument("--db", default=str(Path(__file__).resolve().parent / "data" / "admin.sqlite3"))
    s.set_defaults(func=cmd_setpassword)

    args = p.parse_args(argv)
    if not getattr(args, "func", None):
        args = p.parse_args(["run"] + (argv or []))
    return args.func(args) or 0


if __name__ == "__main__":
    sys.exit(main())
