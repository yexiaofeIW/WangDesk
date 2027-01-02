#!/usr/bin/env python3
"""对管理台 API / RustDesk 客户端兼容 API 的冒烟测试（只用标准库）。

在 admin-server 目录下运行:  python3 tests/test_api.py
"""
import importlib.util
import hashlib
import http.client
import io
import json
import os
import socket
import sys
import tempfile
import threading
import urllib.error
import urllib.request
from urllib.parse import quote
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("rdadmin_server", ROOT / "server.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class Client:
    def __init__(self, base):
        self.base = base
        self.token = None
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def req(self, method, path, body=None, token=None, raw=False):
        data = None
        headers = {}
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            headers["Content-Type"] = "application/json"
        tk = self.token if token is None else token
        if tk:
            headers["Authorization"] = "Bearer " + tk
        r = urllib.request.Request(self.base + path, data=data, headers=headers, method=method)
        try:
            with self.opener.open(r, timeout=5) as resp:
                text = resp.read().decode("utf-8")
                if raw:
                    return resp.status, text
                return resp.status, (json.loads(text) if text else None)
        except urllib.error.HTTPError as e:
            text = e.read().decode("utf-8")
            try:
                return e.code, json.loads(text) if text else None
            except Exception:
                return e.code, text

    def raw_req(self, method, path, data=None, headers=None, token=None):
        h = dict(headers or {})
        tk = self.token if token is None else token
        if tk:
            h["Authorization"] = "Bearer " + tk
        r = urllib.request.Request(self.base + path, data=data, headers=h, method=method)
        try:
            with self.opener.open(r, timeout=5) as resp:
                return resp.status, resp.read(), resp.headers
        except urllib.error.HTTPError as e:
            return e.code, e.read(), e.headers


def main():
    tmp = tempfile.TemporaryDirectory()
    dbpath = os.path.join(tmp.name, "admin.sqlite3")
    db = mod.Database(dbpath)
    uid = db.create_user("admin", "secret123", "管理员", True)
    port = free_port()
    srv = mod.AdminServer(("127.0.0.1", port), mod.Handler, db, str(ROOT / "static"))
    th = threading.Thread(target=srv.serve_forever, daemon=True)
    th.start()
    c = Client(f"http://127.0.0.1:{port}")
    checks = []

    def check(name, cond):
        checks.append((name, bool(cond)))
        print(("PASS " if cond else "FAIL ") + name)
        if not cond:
            raise AssertionError(name)

    # 未登录
    st, body = c.req("GET", "/api/login-options")
    check("login-options []", st == 200 and body == [])
    st, body = c.req("POST", "/api/currentUser", {})
    check("currentUser 401 without token", st == 401)

    # 登录
    st, body = c.req("POST", "/api/login", {"username": "admin", "password": "wrong", "type": "account"})
    check("wrong password 401", st == 401)
    st, body = c.req("POST", "/api/login", {"username": "admin", "password": "secret123", "type": "account"})
    check("admin login", st == 200 and body["type"] == "access_token" and body["access_token"] and body["user"]["is_admin"])
    c.token = body["access_token"]
    st, body = c.req("POST", "/api/currentUser", {"id": "123", "uuid": "u"})
    check("currentUser", st == 200 and body["name"] == "admin")
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    conn.request("POST", "/api/currentUser", body=json.dumps({"id": "", "uuid": ""}),
                 headers={"Content-Type": "application/json",
                          "Authorization": "Bearer " + c.token})
    r1 = conn.getresponse()
    r1.read()
    conn.request("GET", "/api/admin/summary",
                 headers={"Authorization": "Bearer " + c.token})
    r2 = conn.getresponse()
    r2.read()
    check("currentUser POST body does not corrupt next keep-alive request",
          r1.status == 200 and r2.status == 200)
    conn.close()

    # 心跳 + sysinfo（客户端不带 token）
    st, body = c.req("POST", "/api/heartbeat", {"id": "123456789", "uuid": "uuid1", "ver": "7000000", "modified_at": 0}, token="")
    check("heartbeat first", st == 200 and body["modified_at"] == 0)
    st, text = c.req("POST", "/api/sysinfo", {"id": "123456789", "uuid": "uuid1", "hostname": "PC-TEST", "username": "wang", "os": "Windows / 10", "version": "1.5.5", "cpu": "x64", "memory": "16GB"}, token="", raw=True)
    check("sysinfo text", st == 200 and text == "SYSINFO_UPDATED")

    # 管理台：设备
    st, body = c.req("GET", "/api/admin/devices")
    check("device listed & online", st == 200 and len(body["devices"]) == 1 and body["devices"][0]["online"] and body["devices"][0]["hostname"] == "PC-TEST")
    st, g = c.req("POST", "/api/admin/groups", {"name": "财务部"})
    check("group create", st == 200 and g.get("id"))
    gid = g["id"]
    st, s = c.req("POST", "/api/admin/strategies", {"name": "默认策略", "config_options": {"enable-audio": "N", "enable-file-transfer": "Y"}, "is_default": True})
    check("strategy create", st == 200 and s.get("id"))
    sid = s["id"]
    st, body = c.req("PATCH", "/api/admin/devices/123456789", {"alias": "财务-小王", "owner": "王五", "department": "财务部", "note": "测试备注", "group_id": gid, "strategy_id": sid})
    check("device patch", st == 200 and body.get("ok"))
    st, body = c.req("GET", "/api/admin/devices")
    dv = body["devices"][0]
    check("device patch persisted", dv["alias"] == "财务-小王" and dv["group_name"] == "财务部" and dv["owner"] == "王五" and dv["note"] == "测试备注")

    # 心跳应带回策略
    st, body = c.req("POST", "/api/heartbeat", {"id": "123456789", "uuid": "uuid1", "ver": "7000000", "modified_at": 0}, token="")
    check("heartbeat returns strategy", st == 200 and body.get("strategy", {}).get("config_options", {}).get("enable-audio") == "N" and body.get("modified_at", 0) > 0)

    # 客户端登录后拉取数据用的兼容接口
    st, body = c.req("GET", "/api/peers?current=1&pageSize=100&accessible=&status=1")
    check("client /api/peers", st == 200 and body["total"] == 1 and body["data"][0]["id"] == "123456789" and body["data"][0]["info"]["device_name"] == "PC-TEST")
    st, body = c.req("GET", "/api/device-group/accessible?current=1&pageSize=100")
    check("client accessible groups", st == 200 and body["data"][0]["name"] == "财务部")
    st, body = c.req("GET", "/api/users?current=1&pageSize=100&accessible=&status=1")
    check("client /api/users", st == 200 and body["total"] >= 1 and body["data"][0]["name"] == "admin")

    # 地址簿
    st, body = c.req("POST", "/api/ab/settings", {})
    check("ab settings", st == 200 and body["max_peer_one_ab"] >= 100)
    st, body = c.req("POST", "/api/ab/personal", {})
    check("ab personal guid", st == 200 and body["guid"].startswith("p-"))
    personal = body["guid"]
    st, body = c.req("POST", "/api/ab/shared/profiles?current=1&pageSize=100", {})
    check("ab shared profiles", st == 200 and body["total"] >= 1 and body["data"][0]["guid"] == "shared-company")
    shared = body["data"][0]["guid"]
    st, body = c.req("POST", f"/api/ab/peers?ab={shared}", {})
    ids = [x["id"] for x in body["data"]]
    check("shared ab auto has device", st == 200 and "123456789" in ids)
    st, body = c.req("POST", f"/api/ab/peer/add/{personal}", {"id": "987654321", "alias": "家里笔记本", "tags": ["家"], "note": "个人备注"})
    check("ab peer add (empty 200)", st == 200 and body is None)
    st, body = c.req("PUT", f"/api/ab/peer/update/{personal}", {"id": "987654321", "alias": "家里笔记本2", "note": "新备注"})
    check("ab peer update", st == 200)
    st, body = c.req("POST", f"/api/ab/peers?ab={personal}", {})
    check("ab peer listed & updated", st == 200 and body["total"] == 1 and body["data"][0]["alias"] == "家里笔记本2" and body["data"][0]["note"] == "新备注")
    st, body = c.req("POST", f"/api/ab/tag/add/{personal}", {"name": "重要", "color": 12345})
    check("ab tag add", st == 200)
    st, body = c.req("POST", f"/api/ab/tags/{personal}", {})
    check("ab tag list", st == 200 and any(t["name"] == "重要" and t["color"] == 12345 for t in body))
    st, body = c.req("DELETE", f"/api/ab/peer/{personal}", ["987654321"])
    check("ab peer delete", st == 200)
    st, body = c.req("POST", f"/api/ab/peers?ab={personal}", {})
    check("ab peer gone", st == 200 and body["total"] == 0)

    # 添加普通用户，并验证权限
    st, body = c.req("POST", "/api/admin/users", {"username": "colleague", "password": "pass1234", "display_name": "同事"})
    check("admin create user", st == 200 and body.get("ok"))
    c2 = Client(c.base)
    st, body = c2.req("POST", "/api/login", {"username": "colleague", "password": "pass1234", "type": "account"})
    check("normal user login", st == 200 and body["access_token"] and body["user"]["name"] == "colleague" and not body["user"]["is_admin"])
    c2.token = body["access_token"]
    st, body = c2.req("GET", "/api/admin/devices")
    check("normal user cannot admin", st == 403)

    # 二期：托管客户端接口 /api/client/*
    os.environ["RD_CLIENT_PUBLIC_KEY"] = "test-public-key"
    os.environ["RD_CLIENT_ID_SERVER"] = "rd.example.test"
    os.environ["RD_CLIENT_RELAY_SERVER"] = "relay.example.test"
    os.environ["RD_CLIENT_API_SERVER"] = "https://rd.example.test"

    st, body = c.req("GET", "/api/client/bootstrap")
    check("client bootstrap", st == 200 and body["publicKey"] == "test-public-key" and body["idServer"] == "rd.example.test" and body["relayServer"] == "relay.example.test" and body["apiServer"] == "https://rd.example.test")

    st, _ = c.req("GET", "/api/client/devices", token="")
    check("client devices requires auth", st == 401)

    ca = Client(c.base)
    st, body = ca.req("POST", "/api/client/login", {"username": "admin", "password": "secret123"})
    check("client login", st == 200 and body["accessToken"] and body["user"]["username"] == "admin")
    ca.token = body["accessToken"]
    st, body = ca.req("GET", "/api/client/devices")
    check("client admin sees only own devices", st == 200 and body["items"] == [])

    st, body = ca.req("POST", "/api/client/login", {"username": "admin", "password": "wrong"})
    check("client login wrong password", st == 401 and body.get("message"))

    cn = Client(c.base)
    st, body = cn.req("POST", "/api/client/login", {"username": "colleague", "password": "pass1234"})
    check("client normal login", st == 200 and body["user"]["username"] == "colleague")
    cn.token = body["accessToken"]
    st, body = cn.req("GET", "/api/client/devices")
    check("unassigned device hidden from normal user", st == 200 and body["items"] == [])

    st, _ = c.req("POST", "/api/heartbeat", {"id": "222333444", "uuid": "uuid2", "ver": "7000000", "modified_at": 0}, token="")
    st, body = c.req("PATCH", "/api/admin/devices/123456789", {"owner": "colleague"})
    check("assign device owner", st == 200 and body.get("ok"))

    st, body = cn.req("GET", "/api/client/devices")
    check("normal user sees only owned device", st == 200 and [x["rustdeskId"] for x in body["items"]] == ["123456789"])
    check("client device fields", body["items"][0]["name"] == "财务-小王" and body["items"][0]["platform"] == "Windows" and body["items"][0]["online"])

    st, body = ca.req("GET", "/api/client/devices")
    check("client admin also hides unowned devices", st == 200 and body["items"] == [])

    st, body = c2.req("GET", "/api/peers?current=1&pageSize=100&accessible=&status=1")
    check("legacy peers API unchanged", st == 200 and body["total"] == 2)

    st, _ = cn.req("POST", "/api/client/logout", {})
    check("client logout", st == 200)
    st, _ = cn.req("GET", "/api/client/devices")
    check("client token invalid after logout", st == 401)

    # 邀请码注册
    st, _ = Client(c.base).req("GET", "/api/admin/invites")
    check("invites require auth", st == 401)
    st, _ = c2.req("GET", "/api/admin/invites")
    check("invites require admin", st == 403)
    st, body = c.req("POST", "/api/admin/invites", {"max_uses": 1, "expires_days": 7})
    check("admin creates invite", st == 200 and body.get("ok") and body["invite"]["active"] and len(body["invite"]["code"]) == 10)
    invite1 = body["invite"]["code"]
    st, body = c.req("GET", "/api/admin/invites")
    check("admin invite listed", st == 200 and any(x["code"] == invite1 for x in body["invites"]))

    cv = Client(c.base)
    st, body = cv.req("POST", "/api/client/invite/verify", {"inviteCode": "NOPE"})
    check("invalid invite fails pre-check", st == 400 and not body.get("valid"))
    st, body = cv.req("POST", "/api/client/invite/verify", {"inviteCode": invite1})
    check("valid invite passes pre-check", st == 200 and body.get("valid"))
    st, body = c.req("GET", "/api/admin/invites")
    prechecked = next(x for x in body["invites"] if x["code"] == invite1)
    check("invite pre-check does not consume a use", prechecked["used_count"] == 0 and prechecked["active"])

    ci = Client(c.base)
    st, body = ci.req("POST", "/api/client/register", {
        "inviteCode": "NOPE", "username": "invitee", "password": "pass1234",
    })
    check("invalid invite rejected", st == 400 and "邀请码" in body.get("message", ""))
    st, body = ci.req("POST", "/api/client/register", {
        "inviteCode": invite1, "username": "invitee", "password": "pass1234",
        "displayName": "受邀用户",
    })
    check("invite registration logs in", st == 200 and body.get("accessToken") and body["user"]["username"] == "invitee" and not body["user"]["isAdmin"])
    ci.token = body["accessToken"]
    st, body = ci.req("GET", "/api/client/devices")
    check("new registered user has no devices", st == 200 and body["items"] == [])
    st, body = ci.req("POST", "/api/client/register", {
        "inviteCode": invite1, "username": "invitee2", "password": "pass1234",
    })
    check("used-up invite rejected", st == 400 and "上限" in body.get("message", ""))
    st, body = cv.req("POST", "/api/client/invite/verify", {"inviteCode": invite1})
    check("used-up invite fails pre-check", st == 400 and "上限" in body.get("message", ""))

    st, _ = c.req("POST", "/api/heartbeat", {
        "id": "555666777", "uuid": "uuid-invitee", "ver": "7000000", "modified_at": 0,
    }, token="")
    st, body = ci.req("POST", "/api/client/devices/bind", {"id": "555666777", "uuid": "uuid-invitee"})
    check("login user binds current device", st == 200 and body.get("ok") and body.get("owner") == "invitee")
    st, body = ci.req("GET", "/api/client/devices")
    check("auto-bound device appears in own list", st == 200 and [x["rustdeskId"] for x in body["items"]] == ["555666777"])
    st, text = c.req("POST", "/api/sysinfo", {
        "id": "555666777", "uuid": "uuid-invitee", "username": "alice",
        "hostname": "Alice-PC", "os": "Windows",
    }, token="", raw=True)
    check("sysinfo saves card metadata", st == 200 and text == "SYSINFO_UPDATED")
    st, body = ci.req("GET", "/api/client/devices")
    item = body["items"][0]
    check("device list includes card metadata", st == 200 and item.get("username") == "alice" and item.get("hostname") == "Alice-PC")
    st, _ = ci.req("POST", "/api/client/devices/bind", {"id": "555666777"})
    check("binding same device is idempotent", st == 200)

    st, body = c.req("POST", "/api/admin/invites", {"max_uses": 5, "expires_days": 7})
    invite2 = body["invite"]["code"]
    cj = Client(c.base)
    st, body = cj.req("POST", "/api/client/register", {
        "inviteCode": invite2, "username": "other", "password": "pass1234",
    })
    check("second invite registration", st == 200 and body.get("accessToken"))
    cj.token = body["accessToken"]
    st, body = cj.req("POST", "/api/client/devices/bind", {"id": "555666777"})
    check("login rebinds current device to new account", st == 200 and body.get("owner") == "other")
    st, body = ci.req("GET", "/api/client/devices")
    check("previous account no longer owns rebound device", st == 200 and body["items"] == [])
    st, body = cj.req("GET", "/api/client/devices")
    check("new account now sees rebound device", st == 200 and [x["rustdeskId"] for x in body["items"]] == ["555666777"])
    st, body = cj.req("POST", "/api/client/devices/bind", {"id": "777888999"})
    check("binding a not-yet-heartbeat device claims it", st == 200 and body.get("owner") == "other")
    st, body = cj.req("GET", "/api/client/devices")
    check("newly claimed device is visible", st == 200 and {x["rustdeskId"] for x in body["items"]} == {"555666777", "777888999"})
    st, body = c.req("GET", "/api/admin/devices")
    owners = {x["id"]: x.get("owner") for x in body["devices"]}
    check("admin ledger shows rebound owners", st == 200 and owners.get("555666777") == "other" and owners.get("777888999") == "other")
    st, _ = cj.req("POST", "/api/client/logout", {})
    check("logout leaves ownership with last account", st == 200)
    st, body = c.req("GET", "/api/admin/devices")
    owners = {x["id"]: x.get("owner") for x in body["devices"]}
    check("owner survives logout", owners.get("555666777") == "other")
    st, _ = c.req("POST", "/api/heartbeat", {
        "id": "EXISTING1", "uuid": "uuid-existing", "ver": "7000000", "modified_at": 0,
    }, token="")
    st, body = c.req("POST", "/api/client/devices/check-id", {"id": "EXISTING1"})
    check("existing device ID is rejected", st == 409 and "已存在" in body.get("message", ""))
    st, body = c.req("POST", "/api/client/devices/check-id", {"id": "NEWID1234"})
    check("unused device ID is available", st == 200 and body.get("available"))
    st, body = ci.req("POST", "/api/client/devices/check-id", {"id": "NEWID1234"})
    check("signed-in user may check a new device ID", st == 200 and body.get("available"))
    st, body = c.req("POST", "/api/client/devices/check-id", {"id": "1bad"})
    check("invalid changed device ID is rejected", st == 400)

    st, body = c.req("POST", "/api/admin/invites", {"max_uses": 0, "expires_days": 0})
    revoke_id, revoke_code = body["invite"]["id"], body["invite"]["code"]
    st, body = c.req("PATCH", f"/api/admin/invites/{revoke_id}", {"revoked": True})
    check("admin revokes invite", st == 200 and body["invite"]["status"] == "revoked")
    cr = Client(c.base)
    st, body = cr.req("POST", "/api/client/register", {
        "inviteCode": revoke_code, "username": "revoked_user", "password": "pass1234",
    })
    check("revoked invite rejected", st == 400)

    st, body = c.req("POST", "/api/admin/invites", {"max_uses": 5, "expires_days": 1})
    expired_id, expired_code = body["invite"]["id"], body["invite"]["code"]
    db.exec("UPDATE invites SET expires_at=? WHERE id=?", (mod.now_ts() - 1, expired_id))
    st, body = cr.req("POST", "/api/client/register", {
        "inviteCode": expired_code, "username": "expired_user", "password": "pass1234",
    })
    check("expired invite rejected", st == 400 and "过期" in body.get("message", ""))

    st, body = c.req("POST", "/api/admin/invites", {"max_uses": 1, "expires_days": 7})
    duplicate_code = body["invite"]["code"]
    st, body = cr.req("POST", "/api/client/register", {
        "inviteCode": duplicate_code, "username": "admin", "password": "pass1234",
    })
    check("duplicate username rejected", st == 409)
    st, body = cr.req("POST", "/api/client/register", {
        "inviteCode": duplicate_code, "username": "invitee3", "password": "pass1234",
    })
    check("failed registration does not consume invite", st == 200 and body.get("accessToken"))

    # 钉钉扫码登录 / 绑定（用假钉钉 API）
    dt_env = {k: os.environ.get(k) for k in (
        "RD_DINGTALK_CLIENT_ID", "RD_DINGTALK_CLIENT_SECRET",
        "RD_DINGTALK_CORP_ID", "RD_DINGTALK_REDIRECT_URI")}
    os.environ["RD_DINGTALK_CLIENT_ID"] = "ding-test-client"
    os.environ["RD_DINGTALK_CLIENT_SECRET"] = "ding-test-secret"
    os.environ["RD_DINGTALK_CORP_ID"] = "ding-test-corp"
    os.environ["RD_DINGTALK_REDIRECT_URI"] = "https://rd.example.test/api/client/dingtalk/callback"
    old_dingtalk_http = mod.dingtalk_http_json
    dingtalk_user = {"unionId": "union-new-001", "nick": "钉钉测试用户"}

    def fake_dingtalk_http(method, url, payload=None, access_token=""):
        if url.endswith("/v1.0/oauth2/userAccessToken"):
            if (payload or {}).get("code") == "other-corp":
                return {"accessToken": "bad-user-token", "corpId": "other-corp"}
            return {"accessToken": "ding-user-token", "corpId": "ding-test-corp"}
        if url.endswith("/v1.0/contact/users/me"):
            return dict(dingtalk_user)
        raise AssertionError(url)

    mod.dingtalk_http_json = fake_dingtalk_http
    try:
        st, body = c.req("POST", "/api/client/dingtalk/login/start")
        check("dingtalk login start creates QR URL",
              st == 200 and body["authorizeUrl"].startswith("https://login.dingtalk.com/oauth2/auth?")
              and "scope=openid%20corpid" in body["authorizeUrl"]
              and "corpId=ding-test-corp" in body["authorizeUrl"])
        dt_state = body["state"]
        dt_poll = body["pollToken"]
        st, body = c.req("GET", f"/api/client/dingtalk/poll?state={dt_state}&pollToken={dt_poll}")
        check("dingtalk login starts pending", st == 200 and body["status"] == "pending")
        st, page, _hdr = c.raw_req("GET", f"/api/client/dingtalk/callback?authCode=login-code&state={dt_state}")
        check("dingtalk callback shows success page",
              st == 200 and "登录成功" in page.decode("utf-8"))
        st, body = c.req("GET", f"/api/client/dingtalk/poll?state={dt_state}&pollToken={dt_poll}")
        first_login = body
        check("dingtalk login returns managed login token",
              st == 200 and body["status"] == "success"
              and body["accessToken"] and body["user"]["username"].startswith("dingtalk_")
              and body["user"].get("hasPassword") is False)
        st, body = c.req("GET", "/api/client/devices", token=first_login["accessToken"])
        check("dingtalk login token is usable", st == 200 and isinstance(body.get("items"), list))

        # 钉钉新建账号可以设置密码，之后也能账号密码登录
        st, body = c.req(
            "POST", "/api/client/account/password",
            {"newPassword": "dingnewpass567"}, token=first_login["accessToken"])
        check("dingtalk-created user can set password",
              st == 200 and body.get("hasPassword") is True)
        st, body = c.req(
            "POST", "/api/client/login",
            {"username": first_login["user"]["username"], "password": "dingnewpass567"})
        check("new password works for dingtalk account",
              st == 200 and bool(body.get("accessToken")))

        # 同一 unionId 再次扫码应复用同一账号，不重复建号
        st, body = c.req("POST", "/api/client/dingtalk/login/start")
        dt_state2 = body["state"]
        dt_poll2 = body["pollToken"]
        c.raw_req("GET", f"/api/client/dingtalk/callback?authCode=login-code2&state={dt_state2}")
        st, body = c.req("GET", f"/api/client/dingtalk/poll?state={dt_state2}&pollToken={dt_poll2}")
        check("dingtalk login reuses existing account",
              st == 200 and body.get("user", {}).get("id") == first_login["user"]["id"]
              and db.one("SELECT COUNT(*) AS n FROM users WHERE username LIKE 'dingtalk_%'")["n"] == 1)

        # 已有账号扫码绑定
        colleague = db.one("SELECT * FROM users WHERE username='colleague'")
        st, body = c2.req("POST", "/api/client/dingtalk/bind/start", {})
        dt_bind = body
        check("dingtalk bind start works for logged-in user",
              st == 200 and dt_bind.get("authorizeUrl") and dt_bind.get("state"))
        dingtalk_user = {"unionId": "union-existing-001", "nick": "已绑定员工"}
        st, page, _hdr = c.raw_req(
            "GET", f"/api/client/dingtalk/callback?authCode=bind-code&state={dt_bind['state']}")
        st, body = c.req(
            "GET", f"/api/client/dingtalk/poll?state={dt_bind['state']}&pollToken={dt_bind['pollToken']}")
        check("dingtalk bind completes", st == 200 and body["status"] == "success" and body.get("bound") is True)
        st, body = c2.req("GET", "/api/client/dingtalk/binding")
        check("dingtalk binding is reported for current account",
              st == 200 and body["bound"] is True and body["nick"] == "已绑定员工")
        check("dingtalk bind writes binding for existing account",
              db.one("SELECT user_id FROM dingtalk_bindings WHERE union_id='union-existing-001'")["user_id"] == colleague["id"])

        st, body = c2.req(
            "POST", "/api/client/account/password", {"newPassword": "changedpass890"})
        check("password change requires current password", st == 400)
        st, body = c2.req(
            "POST", "/api/client/account/password",
            {"currentPassword": "pass1234", "newPassword": "changedpass890"})
        check("existing password account can change password", st == 200)

        # 非本企业 CorpId 必须拒绝
        st, body = c.req("POST", "/api/client/dingtalk/login/start")
        dt_state3 = body["state"]
        dt_poll3 = body["pollToken"]
        st, page, _hdr = c.raw_req(
            "GET", f"/api/client/dingtalk/callback?authCode=other-corp&state={dt_state3}")
        st, body = c.req("GET", f"/api/client/dingtalk/poll?state={dt_state3}&pollToken={dt_poll3}")
        check("dingtalk rejects non-company CorpId",
              st == 200 and body["status"] == "error" and "仅允许本企业成员登录" in body.get("message", ""))
    finally:
        mod.dingtalk_http_json = old_dingtalk_http
        for k, v in dt_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    # 审计
    st, body = c.req("GET", "/api/admin/audit?limit=50")
    actions = [r["action"] for r in body["audit"]]
    check("audit has login/device_update", "login" in actions and "device_update" in actions)

    # 静态页面
    st, text = c.req("GET", "/", raw=True)
    check("index served", st == 200 and "RustDesk" in text)
    st, text = c.req("GET", "/app.js", raw=True)
    check("app.js served", st == 200 and "loadDevices" in text)
    check("invite admin UI present", "loadInvites" in text)

    # 客户端下载页 / 上传 / 公开下载
    st, body = c.req("GET", "/api/admin/client-package")
    check("client package starts empty", st == 200 and body["package"] is None)
    st, body = c.req("GET", "/api/admin/client-packages")
    check("client package slots exist for windows, macos and android",
          st == 200 and set(body["packages"]) == {"windows", "macos", "android"}
          and body["packages"]["windows"] is None and body["packages"]["macos"] is None
          and body["packages"]["android"] is None)
    st, _body, _hdr = c.raw_req("GET", "/download/client", token="")
    check("client package download 404 before upload", st == 404)
    st, _body, _hdr = c.raw_req("GET", "/download/client/macos", token="")
    check("macos client package download 404 before upload", st == 404)

    zbuf = io.BytesIO()
    with zipfile.ZipFile(zbuf, "w") as zf:
        zf.writestr("rustdesk.exe", b"test-client-binary")
        zf.writestr("VERSION", b"1.5.5")
    package_bytes = zbuf.getvalue()
    package_headers = {
        "Content-Type": "application/zip",
        "X-Package-Filename": "rustdesk-1.5.5-windows.zip",
        "X-Package-Version": "1.5.5",
        "X-Package-Build-Date": "2026-12-27",
    }
    st, _body, _hdr = c.raw_req("POST", "/api/admin/client-package",
                                data=package_bytes, headers=package_headers, token="")
    check("client package upload requires admin", st == 401)
    st, _body, _hdr = c.raw_req("POST", "/api/admin/client-package",
                                data=b"not a zip", headers=package_headers)
    check("invalid client package rejected", st == 400)
    st, payload, _hdr = c.raw_req("POST", "/api/admin/client-package",
                                  data=package_bytes, headers=package_headers)
    package = json.loads(payload).get("package") or {}
    check("client package uploaded",
          st == 200 and package.get("filename") == "rustdesk-1.5.5-windows.zip"
          and package.get("version") == "1.5.5"
          and package.get("buildDate") == "2026-12-27"
          and package.get("size") == len(package_bytes)
          and package.get("sha256") == hashlib.sha256(package_bytes).hexdigest())
    st, body = c.req("GET", "/api/admin/client-package")
    check("client package metadata persists",
          st == 200 and body["package"]["sha256"] == hashlib.sha256(package_bytes).hexdigest())
    st, downloaded, hdr = c.raw_req("GET", "/download/client", token="")
    check("public client package download",
          st == 200 and downloaded == package_bytes
          and hdr.get("Content-Type") == "application/zip"
          and "attachment" in (hdr.get("Content-Disposition") or ""))
    check("download admin UI present", "loadClientDownload" in text)
    check("download admin UI has platform tabs and separate upload dialog",
          "data-client-platform" in text
          and "openClientUploadDialog" in text)
    st, body = c.req("GET", "/api/admin/client-packages")
    check("windows package is present while macos slot remains empty",
          st == 200 and body["packages"]["windows"] is not None
          and body["packages"]["macos"] is None)

    mac_package = b"test-macos-dmg-binary"
    mac_headers = {
        "Content-Type": "application/x-apple-diskimage",
        "X-Package-Filename": "rustdesk-1.5.5-aarch64.dmg",
        "X-Package-Version": "1.5.5",
        "X-Package-Build-Date": "2026-12-27",
    }
    st, _body, _hdr = c.raw_req("POST", "/api/admin/client-packages/macos",
                                data=mac_package,
                                headers={**mac_headers, "X-Package-Filename": "not-a-dmg.zip"})
    check("macos client package must be dmg", st == 400)
    st, payload, _hdr = c.raw_req("POST", "/api/admin/client-packages/macos",
                                  data=mac_package, headers=mac_headers)
    mac_info = json.loads(payload).get("package") or {}
    check("macos client package uploaded",
          st == 200 and mac_info.get("platform") == "macos"
          and mac_info.get("filename") == "rustdesk-1.5.5-aarch64.dmg"
          and mac_info.get("size") == len(mac_package)
          and mac_info.get("sha256") == hashlib.sha256(mac_package).hexdigest())
    st, mac_downloaded, hdr = c.raw_req("GET", "/download/client/macos", token="")
    check("public macos client package download",
          st == 200 and mac_downloaded == mac_package
          and hdr.get("Content-Type") == "application/x-apple-diskimage"
          and "attachment" in (hdr.get("Content-Disposition") or ""))
    st, downloaded, hdr = c.raw_req("GET", "/download/client", token="")
    check("windows download unchanged after macos upload",
          st == 200 and downloaded == package_bytes)

    apk_buf = io.BytesIO()
    with zipfile.ZipFile(apk_buf, "w") as zf:
        zf.writestr("AndroidManifest.xml", b"test-android-manifest")
        zf.writestr("classes.dex", b"test-android-apk-binary")
    apk_bytes = apk_buf.getvalue()
    apk_headers = {
        "Content-Type": "application/vnd.android.package-archive",
        "X-Package-Filename": "WangDesk-1.5.5.apk",
        "X-Package-Version": "1.5.5",
        "X-Package-Build-Date": "2026-12-27",
    }
    st, _body, _hdr = c.raw_req(
        "POST", "/api/admin/client-packages/android", data=apk_bytes,
        headers={**apk_headers, "X-Package-Filename": "not-an-apk.zip"})
    check("android client package must be apk", st == 400)
    st, payload, _hdr = c.raw_req(
        "POST", "/api/admin/client-packages/android", data=apk_bytes,
        headers=apk_headers)
    android_info = json.loads(payload).get("package") or {}
    check("android client package uploaded",
          st == 200 and android_info.get("platform") == "android"
          and android_info.get("filename") == "WangDesk-1.5.5.apk"
          and android_info.get("size") == len(apk_bytes)
          and android_info.get("sha256") == hashlib.sha256(apk_bytes).hexdigest())
    st, android_downloaded, hdr = c.raw_req(
        "GET", "/download/client/android", token="")
    check("public android client package download",
          st == 200 and android_downloaded == apk_bytes
          and hdr.get("Content-Type") == "application/vnd.android.package-archive"
          and "attachment" in (hdr.get("Content-Disposition") or ""))
    st, body = c.req("GET", "/api/client/latest-version?platform=android", token="")
    check("android latest version endpoint uses android package",
          st == 200 and body["version"] == "1.5.5"
          and body["downloadUrl"].endswith("/download/client/android"))
    st, body = c.req("GET", "/api/admin/client-packages")
    check("android package appears in admin payload",
          st == 200 and body["packages"]["android"]["version"] == "1.5.5")

    new_zbuf = io.BytesIO()
    with zipfile.ZipFile(new_zbuf, "w") as zf:
        zf.writestr("rustdesk.exe", b"test-client-binary-v2")
    new_package_bytes = new_zbuf.getvalue()
    new_headers = {
        "Content-Type": "application/zip",
        "X-Package-Filename": "rustdesk-1.5.6-windows.zip",
        "X-Package-Version": "1.5.6",
        "X-Package-Build-Date": "2026-12-28",
    }
    st, _body, _hdr = c.raw_req("POST", "/api/admin/client-packages/windows",
                                data=new_package_bytes,
                                headers={**new_headers, "X-Package-Version": ""})
    check("windows client package requires version", st == 400)
    st, payload, _hdr = c.raw_req("POST", "/api/admin/client-packages/windows",
                                  data=new_package_bytes, headers=new_headers)
    check("new windows client package uploaded", st == 200)
    st, body = c.req("GET", "/api/admin/client-packages")
    latest = body["packages"]["windows"]
    history = body["history"]["windows"]
    check("new version becomes latest and old version is retained",
          latest["version"] == "1.5.6" and len(history) == 1
          and history[0]["version"] == "1.5.5"
          and history[0]["sha256"] == hashlib.sha256(package_bytes).hexdigest())
    st, downloaded, _hdr = c.raw_req("GET", "/download/client", token="")
    check("latest download points to new package", st == 200 and downloaded == new_package_bytes)
    st, old_downloaded, _hdr = c.raw_req("GET", history[0]["downloadPath"], token="")
    check("historical version has a public download", st == 200 and old_downloaded == package_bytes)
    st, body = c.req("GET", "/api/admin/client-package")
    check("legacy latest package endpoint follows new version",
          st == 200 and body["package"]["version"] == "1.5.6")
    st, body = c.req("GET", "/api/admin/audit?limit=50")
    check("client package upload audited",
          "client_package_upload" in [r["action"] for r in body["audit"]])

    # 更新说明 / 客户端版本查询 / 钉钉群通知
    st, body = c.req("GET", "/api/client/latest-version", token="")
    check("latest version endpoint is public",
          st == 200 and body["version"] == "1.5.6"
          and body["downloadUrl"].endswith("/download/client"))
    st, _body = c2.req("PATCH", f"/api/admin/client-packages/windows/{latest['id']}",
                       {"releaseNotes": "修复若干问题\n优化使用体验"})
    check("release notes update requires admin", st == 403)
    st, body = c.req("PATCH", f"/api/admin/client-packages/windows/{latest['id']}",
                     {"releaseNotes": "修复若干问题\n优化使用体验"})
    check("release notes saved", st == 200 and body.get("ok") is True)
    st, body = c.req("GET", "/api/client/latest-version", token="")
    check("latest version includes release notes and download url",
          st == 200 and body["releaseNotes"] == "修复若干问题\n优化使用体验"
          and body["sha256"] == hashlib.sha256(new_package_bytes).hexdigest())
    st, _body = c.req("POST", f"/api/admin/client-packages/windows/{latest['id']}/notify", {})
    check("robot notification requires configuration", st == 503)
    dt_env = {k: os.environ.get(k) for k in (
        "RD_DINGTALK_CLIENT_ID", "RD_DINGTALK_CLIENT_SECRET",
        "RD_DINGTALK_CORP_ID", "RD_DINGTALK_REDIRECT_URI",
        "RD_DINGTALK_ROBOT_CODE", "RD_DINGTALK_OPEN_CONVERSATION_ID")}
    os.environ.update({
        "RD_DINGTALK_CLIENT_ID": "ding-test-client",
        "RD_DINGTALK_CLIENT_SECRET": "ding-test-secret",
        "RD_DINGTALK_CORP_ID": "ding-test-corp",
        "RD_DINGTALK_REDIRECT_URI": "https://rd.example.test/api/client/dingtalk/callback",
        "RD_DINGTALK_ROBOT_CODE": "ding-test-robot",
        "RD_DINGTALK_OPEN_CONVERSATION_ID": "cid-test-group",
    })
    old_dingtalk_http = mod.dingtalk_http_json
    robot_calls = []

    def fake_robot_http(method, url, payload=None, access_token=""):
        if url.endswith("/v1.0/oauth2/accessToken"):
            return {"accessToken": "app-access-token", "expireIn": 7200}
        if url.endswith("/v1.0/robot/groupMessages/send"):
            robot_calls.append((payload, access_token))
            return {"processQueryKey": "process-1"}
        raise AssertionError(url)

    mod.dingtalk_http_json = fake_robot_http
    try:
        st, body = c.req(
            "POST", f"/api/admin/client-packages/windows/{latest['id']}/notify", {})
        check("robot notification sent", st == 200 and body.get("notifiedAt", 0) > 0)
        check("robot notification uses configured robot and group",
              len(robot_calls) == 1
              and robot_calls[0][1] == "app-access-token"
              and robot_calls[0][0]["robotCode"] == "ding-test-robot"
              and robot_calls[0][0]["openConversationId"] == "cid-test-group"
              and robot_calls[0][0]["msgKey"] == "sampleMarkdown")
        robot_param = json.loads(robot_calls[0][0]["msgParam"])
        check("robot notification has version notes and link",
              "1.5.6" in robot_param["text"]
              and "修复若干问题" in robot_param["text"]
              and "/download/client" in robot_param["text"])
        st, body = c.req("GET", "/api/admin/client-packages")
        check("robot notification timestamp is stored",
              body["packages"]["windows"]["notifiedAt"] > 0)

        # 上传新包时带更新说明，上传成功后应自动发送钉钉群通知
        auto_notes = "上传即通知测试\n修复若干问题"
        st, payload, _hdr = c.raw_req(
            "POST", "/api/admin/client-packages/windows",
            data=new_package_bytes,
            headers={**new_headers, "X-Package-Release-Notes": quote(auto_notes)})
        auto_body = json.loads(payload) if payload else {}
        check("upload automatically sends robot notification",
              st == 200
              and (auto_body.get("notification") or {}).get("sent") is True
              and (auto_body.get("notification") or {}).get("notifiedAt", 0) > 0
              and (auto_body.get("package") or {}).get("notifiedAt", 0) > 0
              and len(robot_calls) == 2)
        check("upload release notes are stored",
              (auto_body.get("package") or {}).get("releaseNotes") == auto_notes)
        auto_robot_param = json.loads(robot_calls[1][0]["msgParam"])
        check("auto notification includes uploaded release notes",
              auto_notes in auto_robot_param["text"]
              and "/download/client" in auto_robot_param["text"])
        st, body = c.req("GET", "/api/client/latest-version", token="")
        check("uploaded release notes are public immediately",
              st == 200 and body["releaseNotes"] == auto_notes)
        st, _body, _hdr = c.raw_req(
            "POST", "/api/admin/client-packages/windows",
            data=new_package_bytes,
            headers={**new_headers, "X-Package-Release-Notes": quote("长" * 2000)})
        check("over-encoded upload notes are rejected", st == 400)

        # 钉钉发送异常不应让已成功的上传返回失败
        old_send = mod.dingtalk_send_group_markdown
        mod.dingtalk_send_group_markdown = lambda *a, **k: (_ for _ in ()).throw(
            RuntimeError("simulated notification failure"))
        try:
            st, payload, _hdr = c.raw_req(
                "POST", "/api/admin/client-packages/windows",
                data=new_package_bytes, headers=new_headers)
            fail_body = json.loads(payload) if payload else {}
            check("failed auto notification still reports upload success",
                  st == 200
                  and (fail_body.get("notification") or {}).get("sent") is False
                  and (fail_body.get("notification") or {}).get("error")
                  and (fail_body.get("package") or {}).get("version") == "1.5.6")
        finally:
            mod.dingtalk_send_group_markdown = old_send
    finally:
        mod.dingtalk_http_json = old_dingtalk_http
        for k, v in dt_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    # 删除历史客户端版本
    st, _body = c.req(
        "DELETE", f"/api/admin/client-packages/windows/{history[0]['id']}", token=""
    )
    check("client package delete requires admin", st == 401)
    st, _body = c2.req(
        "DELETE", f"/api/admin/client-packages/windows/{history[0]['id']}"
    )
    check("normal user cannot delete client package", st == 403)
    st, _body = c.req(
        "DELETE", f"/api/admin/client-packages/windows/{latest['id']}"
    )
    check("current client package cannot be deleted", st == 409)
    st, _body = c.req(
        "DELETE", f"/api/admin/client-packages/macos/{history[0]['id']}"
    )
    check("client package delete checks platform", st == 404)
    st, body = c.req(
        "DELETE", f"/api/admin/client-packages/windows/{history[0]['id']}"
    )
    check("historical client package deleted",
          st == 200 and body.get("deletedId") == history[0]["id"])
    st, body = c.req("GET", "/api/admin/client-packages")
    check("delete keeps current package and removes history",
          st == 200 and body["packages"]["windows"]["version"] == "1.5.6"
          and body["history"]["windows"] == [])
    st, _body, _hdr = c.raw_req("GET", history[0]["downloadPath"], token="")
    check("deleted historical download returns 404", st == 404)
    st, downloaded, _hdr = c.raw_req("GET", "/download/client", token="")
    check("current download still works after history delete",
          st == 200 and downloaded == new_package_bytes)
    old_file = srv.download_dir / (
        "windows-" + hashlib.sha256(package_bytes).hexdigest()[:16] + ".zip")
    check("deleted historical package file removed", not old_file.exists())
    st, body = c.req("GET", "/api/admin/audit?limit=50")
    check("client package delete audited",
          "client_package_delete" in [r["action"] for r in body["audit"]])

    # 瑞星 logout 后 token 失效
    st, _ = c.req("POST", "/api/logout", {})
    check("logout", st == 200)
    st, _ = c.req("POST", "/api/currentUser", {})
    check("token invalid after logout", st == 401)

    old_lan_only = os.environ.get("RD_ADMIN_LAN_ONLY")
    old_lan_cidrs = os.environ.get("RD_ADMIN_LAN_CIDRS")
    try:
        os.environ["RD_ADMIN_LAN_ONLY"] = "1"
        os.environ["RD_ADMIN_LAN_CIDRS"] = "192.168.5.0/24"
        check("LAN admin access allowed", mod.admin_access_allowed("192.168.5.20"))
        check("loopback admin access allowed", mod.admin_access_allowed("127.0.0.1"))
        check("public admin access blocked", not mod.admin_access_allowed("203.0.113.10"))
        check("admin page classified as admin surface", mod.is_admin_surface("/"))
        check("admin API classified as admin surface", mod.is_admin_surface("/api/admin/summary"))
        check("managed client API remains public", not mod.is_admin_surface("/api/client/login"))
        check("heartbeat remains public", not mod.is_admin_surface("/api/heartbeat"))
    finally:
        if old_lan_only is None:
            os.environ.pop("RD_ADMIN_LAN_ONLY", None)
        else:
            os.environ["RD_ADMIN_LAN_ONLY"] = old_lan_only
        if old_lan_cidrs is None:
            os.environ.pop("RD_ADMIN_LAN_CIDRS", None)
        else:
            os.environ["RD_ADMIN_LAN_CIDRS"] = old_lan_cidrs

    srv.shutdown()
    srv.server_close()
    db.conn.close()
    tmp.cleanup()
    print("\nALL %d CHECKS PASSED" % len(checks))


if __name__ == "__main__":
    main()
