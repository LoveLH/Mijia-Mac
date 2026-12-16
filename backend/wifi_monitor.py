#!/usr/bin/env python3
"""HomePulse ZTE F50 Pro + Seecom Cloud unified monitoring engine.

Secrets (router admin password, Seecom tokens) are loaded ONLY from gitignored local files:
  1. ~/.config/homepulse/local_secrets.json (primary, 0600)
  2. <repo>/local_secrets.json (optional fallback, gitignored)
Never hardcodes personal passwords or tokens in tracked source files.
"""

from __future__ import annotations

import datetime
import hashlib
import http.cookiejar
import json
import os
import re
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import deque
from pathlib import Path
from typing import Any

SEECOM_BASE = "https://uapp.seecom.com.cn/wechat/interface/ufi-mobile"
DEFAULT_ROUTER_HOST = "http://192.168.0.1"
CONFIG_DIR = Path.home() / ".config" / "homepulse"
PRIMARY_SECRETS_PATH = CONFIG_DIR / "local_secrets.json"
LEDGER_PATH = CONFIG_DIR / "traffic_ledger.json"

# Verified unauthenticated + authenticated telemetry fields on ZTE F50 Pro (MU3356 / F50ProV1.0.0B28)
ZTE_TELEMETRY_CMDS = [
    "loginfo",
    "model_name",
    "hardware_version",
    "wa_inner_version",
    "SSID1",
    "imei",
    "iccid",
    "sim_imsi",
    "sim_slot",
    "dual_sim_support",
    "dual_sim_smart_switch",
    "is_support_esim_ct",
    "is_support_esim_cm",
    "is_support_esim_cu",
    "is_support_psim",
    "network_provider",
    "network_provider_fullname",
    "network_type",
    "network_signalbar",
    "signalbar",
    "Z5g_rsrp",
    "network_lte_rsrp",
    "ppp_status",
    "wan_ipaddr",
    "ipv6_wan_ipaddr",
    "flux_realtime_rx_thrpt",
    "flux_realtime_tx_thrpt",
    "flux_realtime_rx_bytes",
    "flux_realtime_tx_bytes",
    "flux_realtime_time",
    "flux_monthly_rx_bytes",
    "flux_monthly_tx_bytes",
    "flux_monthly_time",
    "flux_clear_date",
    "flux_auto_clear_flow_data_switch",
    "flux_data_volume_limit_size",
    "station_list",
]

ZTE_RADIO_CMDS = (
    "network_information,Lte_ca_status,Nr_ca_status,"
    "qci_4g,qci_5g,ul_qam_4g,dl_qam_4g,ul_qam_5g,dl_qam_5g"
)

# Generic empty fallback when no Seecom token has been configured in local_secrets.json yet
VERIFIED_BASELINE: dict[str, Any] = {
    "source": "unconfigured",
    "source_label": "未接入云端 Token",
    "shortcode": "",
    "device_model": "F50 Pro",
    "wifi_name": "",
    "package_name": "未同步套餐",
    "package_term": "",
    "cycle_index": 0,
    "cycle_total": 0,
    "cycle_start": "",
    "cycle_end": "",
    "used_gb": 0.0,
    "total_gb": 200.0,
    "remaining_gb": 0.0,
    "status_str": "",
    "last_sync_time": "",
}

# Official hidden rules extracted verbatim from Seecom production bundle buyPackages3.B0lZ71sF.js
OFFICIAL_RULES: list[dict[str, str]] = [
    {
        "id": "ct_80g_limit",
        "severity": "warning",
        "title": "中国电信单月 80GB 管控限制（隐藏在购买须知 JS）",
        "detail": "原文：「由于中国电信管控要求，当月电信网络流量会有 80G 的用量限制，超出后为您提供中国移动/中国电信的网络流量，请您务必实名认证并激活移动卡/电信卡。」在 5G 信号正常时若被卡死在 5Mbps，可直接在上方切换中国移动对比。",
    },
    {
        "id": "daily_50g_cutoff",
        "severity": "danger",
        "title": "单日 50GB 公平使用停机红线",
        "detail": "原文：「单台设备当日累计使用流量达到 50GB 后停机，次日 0 点恢复。」",
    },
    {
        "id": "cycle_30_days",
        "severity": "info",
        "title": "30 自然日账期制（与路由器 1 日清零错位）",
        "detail": "年包 360 自然日拆分为 12 期（每 30 天 1 期），当期未用尽流量在周期末日 23:59 清零不结转。",
    },
    {
        "id": "dual_net_pool",
        "severity": "info",
        "title": "双网共享 200GB 池（云端 UI 未拆分单卡用量）",
        "detail": "官方前端仅显示总已用流量；HomePulse 自动按在网 ICCID/运营商分轨记账，接入云端 Token 后还可直接透视 /device/info 原始 JSON。",
    },
]


def _to_int(val: Any, default: int = 0) -> int:
    if val is None or val == "":
        return default
    try:
        return int(float(val))
    except (ValueError, TypeError):
        return default


def _classify_carrier(provider: str, imsi: str = "", iccid: str = "", sim_slot: str = "") -> dict[str, str]:
    p = (provider or "").strip()
    if "电信" in p or imsi.startswith(("46003", "46005", "46011")) or iccid.startswith(("898603", "898611")):
        return {"code": "dx", "name": "中国电信", "short": "电信"}
    if "移动" in p or imsi.startswith(("46000", "46002", "46004", "46007", "46008")) or iccid.startswith(("898600", "898602", "898604", "898607", "898608")):
        return {"code": "yd", "name": "中国移动", "short": "移动"}
    if "联通" in p or imsi.startswith(("46001", "46006", "46009")) or iccid.startswith(("898601", "898606", "898609")):
        return {"code": "lt", "name": "中国联通", "short": "联通"}
    if sim_slot == "1":
        return {"code": "dx", "name": "中国电信", "short": "电信"}
    if sim_slot == "0":
        return {"code": "yd", "name": "中国移动", "short": "移动"}
    return {"code": "unknown", "name": p or "未知网络", "short": p[:2] if p else "未知"}


def parse_token_input(raw_text: str) -> dict[str, str]:
    """Parse token, refreshToken, shortcode from raw token, JSON, headers, or curl command."""
    text = (raw_text or "").strip()
    result: dict[str, str] = {}
    if not text:
        return result

    if text.startswith("{"):
        try:
            obj = json.loads(text)
            if isinstance(obj, dict):
                data = obj.get("data") if isinstance(obj.get("data"), dict) else obj
                for k in ("token", "Authorization", "authorization"):
                    if data.get(k):
                        result["token"] = str(data[k]).strip()
                        break
                for k in ("refreshToken", "refresh_token"):
                    if data.get(k):
                        result["refresh_token"] = str(data[k]).strip()
                        break
                for k in ("shortcode", "defaultShortcode", "shortCode"):
                    if data.get(k):
                        result["shortcode"] = str(data[k]).strip()
                        break
                if result:
                    return result
        except json.JSONDecodeError:
            pass

    m_auth = re.search(r"(?:^|['\"\s-])Authorization\s*:\s*([^\r\n'\"]+)", text, re.IGNORECASE | re.MULTILINE)
    if m_auth:
        result["token"] = m_auth.group(1).strip()

    m_rt = re.search(r"refreshToken['\"\s:=]+([A-Za-z0-9._\-]{12,})", text)
    if m_rt:
        result["refresh_token"] = m_rt.group(1).strip()

    m_sc = re.search(r"shortcode['\"\s:=]+([A-Za-z0-9]{6,16})", text, re.IGNORECASE)
    if m_sc:
        result["shortcode"] = m_sc.group(1).strip()

    if not result and "\n" not in text and " " not in text and len(text) >= 16:
        result["token"] = text

    return result


class LocalSecretsStore:
    """Loads & saves gitignored local config (~/.config/homepulse/local_secrets.json)."""

    def __init__(self) -> None:
        self._lock = threading.RLock()
        self.path = PRIMARY_SECRETS_PATH
        self.data: dict[str, Any] = {
            "router": {
                "host": DEFAULT_ROUTER_HOST,
                "password": "",
                "device_name": "ZTE F50 Pro",
                "ssid": "",
            },
            "seecom": {
                "shortcode": VERIFIED_BASELINE["shortcode"],
                "token": "",
                "refresh_token": "",
                "manual_override": None,
            },
        }
        self._load()

    def _candidate_paths(self) -> list[Path]:
        paths = [PRIMARY_SECRETS_PATH]
        here = Path(__file__).resolve().parent.parent / "local_secrets.json"
        if here not in paths:
            paths.append(here)
        return paths

    def _load(self) -> None:
        with self._lock:
            for p in self._candidate_paths():
                if p.exists():
                    try:
                        loaded = json.loads(p.read_text(encoding="utf-8"))
                        if isinstance(loaded, dict):
                            if isinstance(loaded.get("router"), dict):
                                self.data["router"].update(loaded["router"])
                            if isinstance(loaded.get("seecom"), dict):
                                self.data["seecom"].update(loaded["seecom"])
                            break
                    except Exception:
                        pass

    def save(self) -> None:
        with self._lock:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(json.dumps(self.data, ensure_ascii=False, indent=2), encoding="utf-8")
            try:
                os.chmod(tmp, 0o600)
            except OSError:
                pass
            tmp.replace(self.path)


class ZteF50Client:
    """Direct local client for ZTE F50 Pro (192.168.0.1), always bypassing system HTTP proxy."""

    def __init__(self, secrets: LocalSecretsStore) -> None:
        self._secrets = secrets
        self._lock = threading.RLock()
        self._cj = http.cookiejar.CookieJar()
        self._opener = urllib.request.build_opener(
            urllib.request.ProxyHandler({}),
            urllib.request.HTTPCookieProcessor(self._cj),
        )
        self._logged_in = False
        self._last_login_attempt = 0.0

    @property
    def base_url(self) -> str:
        return str(self._secrets.data["router"].get("host") or DEFAULT_ROUTER_HOST).rstrip("/")

    @property
    def password(self) -> str:
        return str(self._secrets.data["router"].get("password") or "")

    def _headers(self) -> dict[str, str]:
        return {
            "Referer": f"{self.base_url}/index.html",
            "User-Agent": "Mozilla/5.0",
        }

    def ensure_login(self, force: bool = False) -> bool:
        with self._lock:
            if not self.password:
                return False
            now = time.time()
            if not force and self._logged_in:
                return True
            if not force and (now - self._last_login_attempt) < 15.0:
                return self._logged_in
            self._last_login_attempt = now
            try:
                req_ld = urllib.request.Request(
                    f"{self.base_url}/goform/goform_get_cmd_process?isTest=false&cmd=LD&multi_data=1",
                    headers=self._headers(),
                )
                with self._opener.open(req_ld, timeout=2.5) as resp:
                    ld = str(json.loads(resp.read().decode("utf-8", errors="ignore")).get("LD") or "")
                if not ld:
                    self._logged_in = False
                    return False

                h1 = hashlib.sha256(self.password.encode("utf-8")).hexdigest().upper()
                h2 = hashlib.sha256((h1 + ld).encode("utf-8")).hexdigest().upper()
                body = urllib.parse.urlencode({"isTest": "false", "goformId": "LOGIN", "password": h2}).encode("utf-8")
                req_login = urllib.request.Request(
                    f"{self.base_url}/goform/goform_set_cmd_process",
                    data=body,
                    headers=self._headers(),
                )
                with self._opener.open(req_login, timeout=3.0) as resp:
                    res = json.loads(resp.read().decode("utf-8", errors="ignore"))
                self._logged_in = str(res.get("result")) == "0"
                return self._logged_in
            except Exception:
                self._logged_in = False
                return False

    def fetch_snapshot(self, include_radio: bool = True) -> dict[str, Any]:
        ts = time.time()
        with self._lock:
            if self.password and not self._logged_in:
                self.ensure_login(force=False)

            url = (
                f"{self.base_url}/goform/goform_get_cmd_process?isTest=false&cmd="
                + ",".join(ZTE_TELEMETRY_CMDS)
                + f"&multi_data=1&_={int(ts * 1000)}"
            )
            try:
                with self._opener.open(urllib.request.Request(url, headers=self._headers()), timeout=2.2) as resp:
                    raw = json.loads(resp.read().decode("utf-8", errors="ignore"))
            except Exception as exc:
                self._logged_in = False
                return {
                    "connected": False,
                    "error": str(exc),
                    "fetched_at": ts,
                    "host": self.base_url,
                    "password_configured": bool(self.password),
                }

            loginfo = str(raw.get("loginfo") or "")
            if loginfo != "ok" and self.password:
                if self.ensure_login(force=True):
                    try:
                        with self._opener.open(urllib.request.Request(url, headers=self._headers()), timeout=2.2) as resp:
                            raw = json.loads(resp.read().decode("utf-8", errors="ignore"))
                        loginfo = str(raw.get("loginfo") or "")
                    except Exception:
                        pass

            radio: dict[str, Any] = {}
            if include_radio and loginfo == "ok":
                try:
                    r_url = f"{self.base_url}/goform/goform_get_cmd_process?isTest=false&cmd={ZTE_RADIO_CMDS}&multi_data=1&_={int(ts * 1000)}"
                    with self._opener.open(urllib.request.Request(r_url, headers=self._headers()), timeout=2.0) as resp:
                        radio = json.loads(resp.read().decode("utf-8", errors="ignore"))
                except Exception:
                    radio = {}

        rx_bps = _to_int(raw.get("flux_realtime_rx_thrpt"))
        tx_bps = _to_int(raw.get("flux_realtime_tx_thrpt"))
        monthly_rx = _to_int(raw.get("flux_monthly_rx_bytes"))
        monthly_tx = _to_int(raw.get("flux_monthly_tx_bytes"))
        monthly_total = monthly_rx + monthly_tx

        provider = str(raw.get("network_provider_fullname") or raw.get("network_provider") or "")
        imsi = str(raw.get("sim_imsi") or "")
        iccid = str(raw.get("iccid") or "")
        sim_slot = str(raw.get("sim_slot") or "")
        carrier = _classify_carrier(provider, imsi, iccid, sim_slot)

        rsrp_dbm: int | None = None
        for cand in (radio.get("nr_rsrp"), radio.get("Nr_signal_strength"), raw.get("Z5g_rsrp"), raw.get("network_lte_rsrp")):
            if cand not in (None, "", "0"):
                try:
                    rsrp_dbm = int(float(cand))
                    break
                except (ValueError, TypeError):
                    pass

        nr_band = str(radio.get("Nr_bands") or "")
        nr_bw_khz = _to_int(radio.get("Nr_band_widths"))
        nr_bw_mhz = int(nr_bw_khz // 1000) if nr_bw_khz >= 1000 else 0
        nr_snr = str(radio.get("Nr_snr") or "")
        nr_rsrq = str(radio.get("nr_rsrq") or "")
        nr_pci = str(radio.get("Nr_pci") or "")
        qci = str(radio.get("qci_5g") or radio.get("qci_4g") or "")
        dl_qam = str(radio.get("dl_qam_5g") or radio.get("dl_qam_4g") or "")
        ul_qam = str(radio.get("ul_qam_5g") or radio.get("ul_qam_4g") or "")

        stations = raw.get("station_list")
        if not isinstance(stations, list):
            stations = []

        return {
            "connected": True,
            "authenticated": loginfo == "ok",
            "password_configured": bool(self.password),
            "fetched_at": ts,
            "host": self.base_url,
            "model_name": str(raw.get("model_name") or "MU3356"),
            "hardware_version": str(raw.get("hardware_version") or ""),
            "firmware_version": str(raw.get("wa_inner_version") or ""),
            "ssid": str(raw.get("SSID1") or ""),
            "imei": str(raw.get("imei") or ""),
            "iccid": iccid,
            "imsi": imsi,
            "sim_slot": sim_slot,
            "carrier": carrier,
            "network_type": str(raw.get("network_type") or ""),
            "signal_bars": _to_int(raw.get("network_signalbar", raw.get("signalbar"))),
            "rsrp_dbm": rsrp_dbm,
            "rsrq_db": nr_rsrq,
            "snr_db": nr_snr,
            "band": f"n{nr_band}" if nr_band else "",
            "bandwidth_mhz": nr_bw_mhz,
            "pci": nr_pci,
            "qci": qci,
            "dl_qam": dl_qam,
            "ul_qam": ul_qam,
            "ppp_status": str(raw.get("ppp_status") or ""),
            "wan_ip": str(raw.get("wan_ipaddr") or ""),
            "ipv6_wan_ip": str(raw.get("ipv6_wan_ipaddr") or ""),
            "dual_sim_smart_switch": _to_int(raw.get("dual_sim_smart_switch")) == 1,
            "supports_ct": _to_int(raw.get("is_support_esim_ct")) == 1,
            "supports_cm": _to_int(raw.get("is_support_esim_cm")) == 1,
            "rx_bps": rx_bps,
            "tx_bps": tx_bps,
            "rx_mbps": round(rx_bps * 8.0 / 1_000_000.0, 2),
            "tx_mbps": round(tx_bps * 8.0 / 1_000_000.0, 2),
            "monthly_rx_bytes": monthly_rx,
            "monthly_tx_bytes": monthly_tx,
            "monthly_total_gb": round(monthly_total / (1024.0 ** 3), 3),
            "monthly_time_sec": _to_int(raw.get("flux_monthly_time")),
            "realtime_time_sec": _to_int(raw.get("flux_realtime_time")),
            "clear_date": str(raw.get("flux_clear_date") or ""),
            "auto_clear": str(raw.get("flux_auto_clear_flow_data_switch") or "") == "on",
            "station_count": len(stations),
            "stations": stations,
            "raw_radio": radio,
        }

    def switch_carrier(self, target_code: str) -> dict[str, Any]:
        """Switch F50 Pro built-in eSIM locally via verified SET_SIM_SLOT API (1=电信, 0=移动)."""
        slot_map = {"dx": "1", "yd": "0"}
        name_map = {"dx": "中国电信", "yd": "中国移动"}
        if target_code not in slot_map:
            raise ValueError("target 必须为 'dx'（中国电信）或 'yd'（中国移动）")
        if not self.password:
            raise RuntimeError("未配置路由器管理密码（~/.config/homepulse/local_secrets.json）")
        if not self.ensure_login(force=True):
            raise RuntimeError("路由器管理密码登录失败，请检查 local_secrets.json")

        slot = slot_map[target_code]
        body = urllib.parse.urlencode({
            "isTest": "false",
            "goformId": "SET_SIM_SLOT",
            "sim_slot": slot,
            "notCallback": "true",
        }).encode("utf-8")
        with self._lock:
            req = urllib.request.Request(
                f"{self.base_url}/goform/goform_set_cmd_process",
                data=body,
                headers=self._headers(),
            )
            with self._opener.open(req, timeout=8.0) as resp:
                raw_text = resp.read().decode("utf-8", errors="ignore")
            try:
                parsed = json.loads(raw_text)
            except json.JSONDecodeError:
                parsed = {"raw": raw_text}

        if str(parsed.get("result", "")).lower() not in ("success", "0"):
            raise RuntimeError(f"切卡失败：{raw_text}")

        return {
            "ok": True,
            "target": target_code,
            "target_name": name_map[target_code],
            "sim_slot": slot,
            "message": f"已下发切换至{name_map[target_code]}（卡槽 {slot}），随身 WiFi 重拨约需 15–35 秒",
        }


class SeecomCloudClient:
    """Reverse-engineered Seecom H5 API client with auto /auth/refreshToken rotation."""

    def __init__(self, secrets: LocalSecretsStore) -> None:
        self._secrets = secrets
        self._lock = threading.RLock()
        self.last_live: dict[str, Any] | None = None
        self.last_raw_device: dict[str, Any] | None = None
        self.last_raw_packages: dict[str, Any] | None = None
        self.last_error: str = ""
        self.last_fetch_ts: float = 0.0

    @property
    def shortcode(self) -> str:
        return str(self._secrets.data["seecom"].get("shortcode") or VERIFIED_BASELINE["shortcode"])

    @property
    def token(self) -> str:
        return str(self._secrets.data["seecom"].get("token") or "")

    @property
    def refresh_token(self) -> str:
        return str(self._secrets.data["seecom"].get("refresh_token") or "")

    @property
    def has_token(self) -> bool:
        return bool(self.token)

    def _request(
        self,
        path: str,
        payload: dict[str, Any] | None = None,
        override_auth: str | None = None,
        allow_refresh: bool = True,
    ) -> dict[str, Any]:
        url = path if path.startswith("http") else f"{SEECOM_BASE}{path}"
        auth = override_auth if override_auth is not None else self.token
        headers = {
            "Content-Type": "application/json",
            "platform": "h5",
            "Op-source": "h5",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 MicroMessenger/6.8.0",
        }
        if auth:
            headers["Authorization"] = auth
        data = json.dumps(payload or {}).encode("utf-8")
        req = urllib.request.Request(url, data=data, headers=headers, method="POST")
        with urllib.request.urlopen(req, timeout=12.0) as resp:
            res = json.loads(resp.read().decode("utf-8", errors="ignore"))

        code = str(res.get("code", ""))
        if code in ("10003", "401") and allow_refresh and self.refresh_token:
            if self._rotate_token():
                return self._request(path, payload=payload, allow_refresh=False)
        return res

    def _rotate_token(self) -> bool:
        try:
            res = self._request("/auth/refreshToken", payload={}, override_auth=self.refresh_token, allow_refresh=False)
            if str(res.get("code")) == "200" and isinstance(res.get("data"), dict):
                if res["data"].get("token"):
                    self._secrets.data["seecom"]["token"] = str(res["data"]["token"])
                if res["data"].get("refreshToken"):
                    self._secrets.data["seecom"]["refresh_token"] = str(res["data"]["refreshToken"])
                self._secrets.save()
                return True
        except Exception:
            pass
        return False

    def configure(self, raw_input: str = "", token: str = "", refresh_token: str = "", shortcode: str = "", clear: bool = False) -> dict[str, Any]:
        with self._lock:
            if clear:
                self._secrets.data["seecom"]["token"] = ""
                self._secrets.data["seecom"]["refresh_token"] = ""
                self._secrets.save()
                self.last_live = None
                self.last_raw_device = None
                self.last_raw_packages = None
                self.last_error = ""
                return {"ok": True, "message": "已清除云端 Token，切换为基线 + 本机增量模式"}

            parsed = parse_token_input(raw_input)
            final_token = (token or parsed.get("token") or "").strip()
            final_rt = (refresh_token or parsed.get("refresh_token") or "").strip()
            final_sc = (shortcode or parsed.get("shortcode") or self.shortcode).strip()
            if not final_token:
                raise ValueError("未识别出 Authorization Token，请粘贴 token、请求头或 curl 命令")

            self._secrets.data["seecom"]["token"] = final_token
            if final_rt:
                self._secrets.data["seecom"]["refresh_token"] = final_rt
            if final_sc:
                self._secrets.data["seecom"]["shortcode"] = final_sc
            self._secrets.save()

        res = self.fetch_live()
        if not res.get("ok"):
            raise RuntimeError(res.get("error") or "云端 Token 校验失败")
        return {"ok": True, "message": "云端 API 接入成功，已同步最新真实用量"}

    def set_manual_sync(self, used_gb: float, total_gb: float = 200.0) -> dict[str, Any]:
        with self._lock:
            used = round(max(0.0, float(used_gb)), 2)
            total = round(max(1.0, float(total_gb)), 2)
            self._secrets.data["seecom"]["manual_override"] = {
                "used_gb": used,
                "total_gb": total,
                "remaining_gb": round(max(0.0, total - used), 2),
                "sync_time": time.strftime("%Y.%m.%d %H:%M:%S"),
            }
            self._secrets.save()
            return {"ok": True, "message": f"已校准云端基线为 {used:.2f} / {total:.0f} GB"}

    def fetch_live(self) -> dict[str, Any]:
        if not self.has_token:
            return {"ok": False, "error": "未配置 Seecom Token"}
        try:
            dev_res = self._request("/device/info", {"shortcode": self.shortcode})
            pkg_res = self._request("/package/myPackages", {"shortcode": self.shortcode})
        except Exception as exc:
            self.last_error = str(exc)
            return {"ok": False, "error": str(exc)}

        if str(dev_res.get("code")) != "200":
            msg = str(dev_res.get("msg") or f"device/info code={dev_res.get('code')}")
            self.last_error = msg
            return {"ok": False, "error": msg}

        d = dev_res.get("data") or {}
        used_mb = float(d.get("usedFlow") or 0)
        total_mb = float(d.get("totalFlow") or 204800)
        used_gb = round(used_mb / 1024.0, 2)
        total_gb = round(total_mb / 1024.0, 2)
        remaining_gb = round(max(0.0, total_gb - used_gb), 2)

        cycle_index = VERIFIED_BASELINE["cycle_index"]
        cycle_total = VERIFIED_BASELINE["cycle_total"]
        cycle_start = VERIFIED_BASELINE["cycle_start"]
        cycle_end = VERIFIED_BASELINE["cycle_end"]

        if str(pkg_res.get("code")) == "200" and isinstance(pkg_res.get("data"), dict):
            cur = pkg_res["data"].get("currentPackages") or []
            if cur:
                p0 = cur[0]
                if p0.get("usedTraffic") is not None:
                    used_gb = round(float(p0["usedTraffic"]), 2)
                if p0.get("totalTraffic") is not None:
                    total_gb = round(float(p0["totalTraffic"]), 2)
                if p0.get("residualFlow") is not None:
                    remaining_gb = round(float(p0["residualFlow"]), 2)
                if p0.get("currentMonthNub") is not None:
                    cycle_index = int(p0["currentMonthNub"])
                if p0.get("totalMonths") is not None:
                    cycle_total = int(p0["totalMonths"])
                cm = str(p0.get("currentMonth") or "")
                if "-" in cm:
                    parts = [x.strip().replace(".", "-") for x in cm.split("-", 1)]
                    if len(parts) == 2:
                        cycle_start, cycle_end = parts[0], parts[1]

        # Real Seecom API returns ISO-8601 UTC in synTime (e.g. "2026-12-16T07:36:56.000+00:00")
        last_syn_str = ""
        syn_raw = d.get("synTime") or d.get("lastSynTime")
        if isinstance(syn_raw, (int, float)) and syn_raw > 1e12:
            last_syn_str = time.strftime("%Y.%m.%d %H:%M:%S", time.localtime(syn_raw / 1000.0))
        elif isinstance(syn_raw, str) and syn_raw.strip():
            try:
                iso = syn_raw.strip().replace("Z", "+00:00")
                dt_utc = datetime.datetime.fromisoformat(iso)
                dt_local = dt_utc.astimezone()
                last_syn_str = dt_local.strftime("%Y.%m.%d %H:%M:%S")
            except ValueError:
                last_syn_str = syn_raw.strip()

        # Parse embedded reportInfo for dual-carrier signals, dailyUsedFlux, and platform limitSpeed flag
        report_daily_gb = 0.0
        platform_limit_speed = "0"
        dx_signal = ""
        yd_signal = ""
        report_str = d.get("reportInfo")
        if isinstance(report_str, str) and report_str.startswith("{"):
            try:
                rep = json.loads(report_str)
                for item in rep.get("data") or []:
                    if not isinstance(item, dict):
                        continue
                    k = item.get("key")
                    if k == "mobileNet":
                        df_mb = float(item.get("dailyUsedFlux") or 0)
                        if df_mb > 0:
                            report_daily_gb = round(df_mb / 1024.0, 2)
                    elif k == "network":
                        platform_limit_speed = str(item.get("limitSpeed") or "0")
                    elif k == "aboutDevice":
                        for s_item in item.get("signalList") or []:
                            if isinstance(s_item, dict):
                                if "imei1" in s_item and s_item.get("signalStrength"):
                                    yd_signal = str(s_item["signalStrength"])
                                if "imei2" in s_item and s_item.get("signalStrength"):
                                    dx_signal = str(s_item["signalStrength"])
            except Exception:
                pass

        # Parse real cardInfoList
        dx_channel = ""
        yd_channel = ""
        dx_iccid = ""
        yd_iccid = ""
        for card in d.get("cardInfoList") or []:
            if not isinstance(card, dict):
                continue
            ct = str(card.get("cardType") or card.get("operatorType") or "").lower()
            if ct == "dx":
                dx_channel = str(card.get("operatorName") or "")
                dx_iccid = str(card.get("iccid") or "")
            elif ct == "yd":
                yd_channel = str(card.get("operatorName") or "")
                yd_iccid = str(card.get("iccid") or "")

        # Sanitized JSON copy for UI raw inspector (strip wifiPwd & reportInfo token)
        sanitized = dict(d)
        if "wifiPwd" in sanitized:
            sanitized["wifiPwd"] = "***"
        if "reportInfo" in sanitized:
            sanitized["reportInfo"] = "(已解析：双卡信号/当日用量/限速标志)"

        with self._lock:
            self.last_raw_device = {"code": dev_res.get("code"), "data": sanitized}
            self.last_raw_packages = pkg_res
            self.last_fetch_ts = time.time()
            self.last_error = ""
            self.last_live = {
                "source": "live_cloud",
                "source_label": "Seecom 云端实时接口",
                "shortcode": str(d.get("shortcode") or self.shortcode),
                "device_model": str(d.get("fullname") or d.get("seriesName") or "F50 Pro"),
                "wifi_name": str(d.get("wifiName") or ""),
                "package_name": str(d.get("packageName") or VERIFIED_BASELINE["package_name"]),
                "package_term": str(d.get("term") or VERIFIED_BASELINE["package_term"]),
                "cycle_index": cycle_index,
                "cycle_total": cycle_total,
                "cycle_start": cycle_start,
                "cycle_end": cycle_end,
                "used_gb": used_gb,
                "used_mb": round(used_mb, 2),
                "total_gb": total_gb,
                "remaining_gb": remaining_gb,
                "status_str": str(d.get("statusStr") or "正常使用"),
                "last_sync_time": last_syn_str,
                "report_daily_gb": report_daily_gb,
                "platform_limit_speed": platform_limit_speed,
                "dx_channel": dx_channel,
                "yd_channel": yd_channel,
                "dx_signal": dx_signal,
                "yd_signal": yd_signal,
                "dx_iccid": dx_iccid,
                "yd_iccid": yd_iccid,
            }
        return {"ok": True}

    def trigger_refresh_usage(self) -> dict[str, Any]:
        if not self.has_token:
            raise RuntimeError("请先接入 Seecom Token 才能远程触发「用量刷新」")
        self._request("/device/lastFlushFlows", {"shortcode": self.shortcode})
        self._request("/device/refreshUsage", {"shortcode": self.shortcode, "userTrigger": True})
        res = self.fetch_live()
        if not res.get("ok"):
            raise RuntimeError(res.get("error") or "刷新失败")
        return {"ok": True, "message": "已向运营商请求同步最新流量"}

    def get_view(self) -> dict[str, Any]:
        with self._lock:
            if self.last_live:
                out = dict(self.last_live)
            else:
                out = dict(VERIFIED_BASELINE)
                mo = self._secrets.data["seecom"].get("manual_override")
                if isinstance(mo, dict) and mo.get("used_gb") is not None:
                    out["source"] = "manual_sync"
                    out["source_label"] = "手动校准 + 本机增量"
                    out["used_gb"] = float(mo["used_gb"])
                    out["total_gb"] = float(mo["total_gb"])
                    out["remaining_gb"] = float(mo["remaining_gb"])
                    out["last_sync_time"] = str(mo.get("sync_time") or out["last_sync_time"])

            out["token_configured"] = self.has_token
            out["refresh_token_configured"] = bool(self.refresh_token)
            out["last_error"] = self.last_error
            if self.last_raw_device:
                out["raw_device_json"] = json.dumps(self.last_raw_device, ensure_ascii=False, indent=2)
            else:
                out["raw_device_json"] = ""
            return out


class WifiMonitorService:
    """Unified background sampler + ledger + throttle radar + cloud & router controller."""

    def __init__(self) -> None:
        self.secrets = LocalSecretsStore()
        self.zte = ZteF50Client(self.secrets)
        self.cloud = SeecomCloudClient(self.secrets)
        self._lock = threading.RLock()
        self._history: deque[dict[str, Any]] = deque(maxlen=60)
        self._last_rx: int | None = None
        self._last_tx: int | None = None
        self._last_iccid: str = ""
        self._sustained_cap_hits: int = 0
        self._last_save_ts: float = 0.0
        self.last_speedtest: dict[str, Any] | None = None
        self.latest_router: dict[str, Any] = {"connected": False, "error": "初始化中…"}

        self.ledger: dict[str, Any] = {
            "tracking_since": time.strftime("%Y-%m-%d %H:%M:%S"),
            "daily_bytes": {},
            "carrier_bytes": {
                "dx": {"name": "中国电信", "rx": 0, "tx": 0},
                "yd": {"name": "中国移动", "rx": 0, "tx": 0},
            },
            "since_sync_bytes": 0,
            "anomalies": [],
            "peak_rx_mbps": 0.0,
            "peak_tx_mbps": 0.0,
        }
        self._load_ledger()

        # First synchronous sample + immediate live cloud fetch if token is configured
        self._sample_once(include_radio=True)
        if self.cloud.has_token:
            self.cloud.fetch_live()
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._poll_loop, daemon=True)
        self._thread.start()

    def _load_ledger(self) -> None:
        if not LEDGER_PATH.exists():
            return
        try:
            loaded = json.loads(LEDGER_PATH.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                self.ledger.update(loaded)
        except Exception:
            pass

    def _save_ledger(self, force: bool = False) -> None:
        now = time.time()
        if not force and (now - self._last_save_ts) < 12.0:
            return
        self._last_save_ts = now
        LEDGER_PATH.parent.mkdir(parents=True, exist_ok=True)
        tmp = LEDGER_PATH.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.ledger, ensure_ascii=False, indent=2), encoding="utf-8")
        tmp.replace(LEDGER_PATH)

    def _poll_loop(self) -> None:
        tick = 0
        last_cloud_ts = time.time() if self.cloud.last_live else 0.0
        while not self._stop.is_set():
            tick += 1
            # Fetch deep 5G radio info every 4th tick (~6s), throughput every 1.5s
            self._sample_once(include_radio=(tick % 4 == 0))
            now = time.time()
            if self.cloud.has_token and (now - last_cloud_ts) >= 120.0:
                last_cloud_ts = now
                res = self.cloud.fetch_live()
                if res.get("ok"):
                    with self._lock:
                        self.ledger["since_sync_bytes"] = 0
                        self._save_ledger(force=True)
            self._stop.wait(1.5)

    def _sample_once(self, include_radio: bool = False) -> None:
        prev_radio = self.latest_router if self.latest_router.get("connected") else {}
        snap = self.zte.fetch_snapshot(include_radio=include_radio)
        if snap.get("connected") and not include_radio:
            # Preserve cached deep radio metrics between 6s refreshes
            for k in ("band", "bandwidth_mhz", "rsrq_db", "snr_db", "pci", "qci", "dl_qam", "ul_qam"):
                if not snap.get(k) and prev_radio.get(k):
                    snap[k] = prev_radio[k]

        with self._lock:
            self.latest_router = snap
            if not snap.get("connected"):
                return

            now = float(snap.get("fetched_at") or time.time())
            rx_mbps = float(snap["rx_mbps"])
            tx_mbps = float(snap["tx_mbps"])
            carrier = snap["carrier"]
            code = carrier["code"]
            iccid = str(snap.get("iccid") or "")

            self._history.append({
                "t": round(now, 1),
                "rx_mbps": rx_mbps,
                "tx_mbps": tx_mbps,
            })

            if rx_mbps > self.ledger.get("peak_rx_mbps", 0.0):
                self.ledger["peak_rx_mbps"] = round(rx_mbps, 2)
            if tx_mbps > self.ledger.get("peak_tx_mbps", 0.0):
                self.ledger["peak_tx_mbps"] = round(tx_mbps, 2)

            if 4.2 <= rx_mbps <= 5.8 or 4.2 <= tx_mbps <= 5.8:
                self._sustained_cap_hits += 1
            elif rx_mbps > 6.8 or tx_mbps > 6.8:
                self._sustained_cap_hits = 0
            elif rx_mbps < 1.5 and tx_mbps < 1.5:
                self._sustained_cap_hits = max(0, self._sustained_cap_hits - 1)

            cur_rx = int(snap["monthly_rx_bytes"])
            cur_tx = int(snap["monthly_tx_bytes"])
            d_rx = 0
            d_tx = 0
            if self._last_rx is not None and self._last_tx is not None:
                if iccid and self._last_iccid and iccid != self._last_iccid:
                    anoms = self.ledger.setdefault("anomalies", [])
                    anoms.append(f"{time.strftime('%H:%M:%S')} 检测到切卡 ({self._last_iccid[-6:]} -> {iccid[-6:]})")
                    self.ledger["anomalies"] = anoms[-10:]
                else:
                    if cur_rx >= self._last_rx:
                        d_rx = cur_rx - self._last_rx
                    else:
                        anoms = self.ledger.setdefault("anomalies", [])
                        anoms.append(
                            f"{time.strftime('%H:%M:%S')} 路由计数回跳 ({self._last_rx / (1024**3):.2f}G -> {cur_rx / (1024**3):.2f}G)"
                        )
                        self.ledger["anomalies"] = anoms[-10:]
                        d_rx = int(snap["rx_bps"] * 1.5)
                    d_tx = (cur_tx - self._last_tx) if cur_tx >= self._last_tx else int(snap["tx_bps"] * 1.5)
                    if d_rx > 500 * 1024 * 1024:
                        d_rx = int(snap["rx_bps"] * 1.5)
                    if d_tx > 500 * 1024 * 1024:
                        d_tx = int(snap["tx_bps"] * 1.5)

            self._last_rx = cur_rx
            self._last_tx = cur_tx
            self._last_iccid = iccid

            day_key = time.strftime("%Y-%m-%d", time.localtime(now))
            day_b = self.ledger["daily_bytes"].setdefault(day_key, {"rx": 0, "tx": 0, "by_carrier": {}})
            day_b["rx"] += d_rx
            day_b["tx"] += d_tx
            day_b["by_carrier"][code] = day_b["by_carrier"].get(code, 0) + d_rx + d_tx

            cb = self.ledger["carrier_bytes"].setdefault(code, {"name": carrier["name"], "rx": 0, "tx": 0})
            cb["rx"] += d_rx
            cb["tx"] += d_tx

            self.ledger["since_sync_bytes"] = int(self.ledger.get("since_sync_bytes", 0)) + d_rx + d_tx
            self._save_ledger()

    def run_speedtest(self) -> dict[str, Any]:
        """Bounded ~1.5MB / 3.5s direct downstream probe (bypasses system proxy) to verify 5Mbps throttling."""
        probe_urls = [
            "https://dldir1.qq.com/weixin/Windows/WeChatSetup.exe",
            "https://mirrors.aliyun.com/ubuntu/ls-lR.gz",
            "https://speed.cloudflare.com/__down?bytes=2500000",
        ]
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        max_bytes = 2_500_000
        max_sec = 4.0
        last_err = ""
        for url in probe_urls:
            try:
                req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0", "Range": "bytes=0-2999999"})
                t0 = time.monotonic()
                first_t = None
                total = 0
                with opener.open(req, timeout=5.0) as resp:
                    while True:
                        chunk = resp.read(65536)
                        if not chunk:
                            break
                        if first_t is None:
                            first_t = time.monotonic()
                        total += len(chunk)
                        if total >= max_bytes or (time.monotonic() - t0) >= max_sec:
                            break
                elapsed = max(0.05, time.monotonic() - (first_t or t0))
                if total < 131072:
                    last_err = f"样本过小 ({total}B)"
                    continue
                mbps = round(total * 8.0 / elapsed / 1_000_000.0, 2)
                res = {
                    "ok": True,
                    "rx_mbps": mbps,
                    "bytes_mb": round(total / (1024.0 * 1024.0), 2),
                    "elapsed_sec": round(elapsed, 2),
                    "host": urllib.parse.urlparse(url).netloc,
                    "tested_at": time.strftime("%H:%M:%S"),
                }
                with self._lock:
                    self.last_speedtest = res
                    if mbps > self.ledger.get("peak_rx_mbps", 0.0):
                        self.ledger["peak_rx_mbps"] = mbps
                        self._save_ledger(force=True)
                return res
            except Exception as exc:
                last_err = str(exc)
        raise RuntimeError(f"测速失败：{last_err}")

    def switch_carrier(self, target: str) -> dict[str, Any]:
        res = self.zte.switch_carrier(target)
        # Clear previous speedtest since carrier changed
        with self._lock:
            self.last_speedtest = None
            self._sustained_cap_hits = 0
        return res

    def configure_cloud(self, raw_input: str = "", shortcode: str = "", clear: bool = False) -> dict[str, Any]:
        res = self.cloud.configure(raw_input=raw_input, shortcode=shortcode, clear=clear)
        if not clear:
            with self._lock:
                self.ledger["since_sync_bytes"] = 0
                self._save_ledger(force=True)
        return res

    def refresh_cloud(self) -> dict[str, Any]:
        res = self.cloud.trigger_refresh_usage()
        with self._lock:
            self.ledger["since_sync_bytes"] = 0
            self._save_ledger(force=True)
        return res

    def manual_sync(self, used_gb: float, total_gb: float = 200.0) -> dict[str, Any]:
        res = self.cloud.set_manual_sync(used_gb=used_gb, total_gb=total_gb)
        with self._lock:
            self.ledger["since_sync_bytes"] = 0
            self._save_ledger(force=True)
        return res

    def get_status(self) -> dict[str, Any]:
        with self._lock:
            router = dict(self.latest_router)
            router.pop("raw_radio", None)
            day_key = time.strftime("%Y-%m-%d")
            today = self.ledger["daily_bytes"].get(day_key, {"rx": 0, "tx": 0, "by_carrier": {}})
            today_gb = round((int(today["rx"]) + int(today["tx"])) / (1024.0 ** 3), 3)
            since_sync_gb = round(int(self.ledger.get("since_sync_bytes", 0)) / (1024.0 ** 3), 3)
            history = list(self._history)
            peak_rx = float(self.ledger.get("peak_rx_mbps", 0.0))
            peak_tx = float(self.ledger.get("peak_tx_mbps", 0.0))
            anomalies = list(self.ledger.get("anomalies", []))[-6:]
            speedtest = dict(self.last_speedtest) if self.last_speedtest else None
            sustained = self._sustained_cap_hits

            carriers: dict[str, Any] = {}
            for code in ("dx", "yd"):
                c = self.ledger["carrier_bytes"].get(code, {"name": "中国电信" if code == "dx" else "中国移动", "rx": 0, "tx": 0})
                tot_b = int(c.get("rx", 0)) + int(c.get("tx", 0))
                carriers[code] = {
                    "code": code,
                    "name": c.get("name", code),
                    "total_gb": round(tot_b / (1024.0 ** 3), 3),
                    "today_gb": round(int(today.get("by_carrier", {}).get(code, 0)) / (1024.0 ** 3), 3),
                }

        cloud = self.cloud.get_view()
        total_gb = float(cloud.get("total_gb") or 200.0)
        cloud_used_gb = float(cloud.get("used_gb") or 0.0)
        is_live_cloud = cloud.get("source") == "live_cloud"
        # When real live Seecom API is connected, show EXACT cloud API value with ZERO artificial local delta
        if is_live_cloud:
            est_used_gb = round(cloud_used_gb, 2)
            est_rem_gb = round(float(cloud.get("remaining_gb") or max(0.0, total_gb - cloud_used_gb)), 2)
            effective_delta_gb = 0.0
        else:
            est_used_gb = round(min(total_gb, cloud_used_gb + since_sync_gb), 2)
            est_rem_gb = round(max(0.0, total_gb - est_used_gb), 2)
            effective_delta_gb = round(since_sync_gb, 3)
        used_pct = round(min(100.0, (est_used_gb / total_gb * 100.0) if total_gb > 0 else 0.0), 1)

        # Prefer device-reported real dailyUsedFlux (from cloud reportInfo) when higher than local process delta
        report_daily_gb = float(cloud.get("report_daily_gb") or 0.0)
        effective_today_gb = round(max(today_gb, report_daily_gb), 2)

        days_left = 1
        hours_left = 0.0
        daily_budget_gb = est_rem_gb
        end_str = str(cloud.get("cycle_end") or "")
        if end_str:
            try:
                end_dt = datetime.datetime.strptime(end_str, "%Y-%m-%d").replace(hour=23, minute=59, second=59)
                diff = max(0.0, (end_dt - datetime.datetime.now()).total_seconds())
                hours_left = round(diff / 3600.0, 1)
                days_left = max(1, int(diff // 86400) + (1 if diff % 86400 > 0 else 0))
                daily_budget_gb = round(est_rem_gb / days_left, 2)
            except ValueError:
                pass

        # Honest throttle radar state
        throttle_state = "idle"
        throttle_badge = "空闲"
        throttle_detail = "点击「测速」用约 1.5MB 流量实测当前是否卡死在 5Mbps。"
        if not router.get("connected"):
            throttle_state = "offline"
            throttle_badge = "未连接随身WiFi"
            throttle_detail = "当前未接入 192.168.0.1 随身 WiFi 局域网，仅展示云端账单。"
        elif speedtest and speedtest.get("ok"):
            m = float(speedtest["rx_mbps"])
            bars = int(router.get("signal_bars", 0))
            if 3.0 <= m <= 6.2 and bars >= 3:
                throttle_state = "throttled"
                throttle_badge = f"疑似限速 {m:.1f}M"
                throttle_detail = f"信号 {bars} 格（{router.get('band') or '5G'} {router.get('rsrp_dbm')} dBm）但实测直连仅 ↓{m:.2f} Mbps，疑似触发运营商 5Mbps 限速。"
            elif m > 10.0:
                throttle_state = "normal"
                throttle_badge = f"未限速 {m:.1f}M"
                throttle_detail = f"实测直连 ↓{m:.2f} Mbps（{speedtest['tested_at']}），当前无 5Mbps 限速。"
            else:
                throttle_state = "slow"
                throttle_badge = f"偏慢 {m:.1f}M"
                throttle_detail = f"实测直连 ↓{m:.2f} Mbps（{speedtest['tested_at']}），建议切卡对比。"
        elif sustained >= 3:
            throttle_state = "throttled"
            throttle_badge = "持续 ~5M 封顶"
            throttle_detail = "连续监测到速率平顶在 4.2–5.8 Mbps 区间，疑似触发 5Mbps 限速。"
        elif float(router.get("rx_mbps", 0)) > 7.5 or float(router.get("tx_mbps", 0)) > 7.5:
            throttle_state = "normal"
            throttle_badge = "高速运行"
            throttle_detail = "实时吞吐已突破 7.5 Mbps，当前未限速。"

        router_gb = float(router.get("monthly_total_gb", 0.0)) if router.get("connected") else None
        gap_gb = round(cloud_used_gb - router_gb, 2) if router_gb is not None else None

        return {
            "router": router,
            "cloud": cloud,
            "cycle": {
                "cloud_used_gb": round(cloud_used_gb, 2),
                "local_delta_gb": effective_delta_gb,
                "estimated_used_gb": est_used_gb,
                "total_gb": total_gb,
                "remaining_gb": est_rem_gb,
                "used_pct": used_pct,
                "days_left": days_left,
                "hours_left": hours_left,
                "daily_budget_gb": daily_budget_gb,
            },
            "ledger": {
                "tracking_since": self.ledger.get("tracking_since"),
                "today_gb": effective_today_gb,
                "daily_limit_gb": 50.0,
                "daily_limit_pct": round(min(100.0, effective_today_gb / 50.0 * 100.0), 1),
                "carriers": carriers,
                "peak_rx_mbps": peak_rx,
                "peak_tx_mbps": peak_tx,
                "anomalies": anomalies,
                "history": history,
            },
            "throttle": {
                "state": throttle_state,
                "badge": throttle_badge,
                "detail": throttle_detail,
                "last_speedtest": speedtest,
            },
            "discrepancy": {
                "router_gb": router_gb,
                "cloud_gb": round(cloud_used_gb, 2),
                "gap_gb": gap_gb,
                "router_clear_date": str(router.get("clear_date") or "1"),
                "cloud_cycle": f"{cloud.get('cycle_start')} ~ {cloud.get('cycle_end')}",
            },
            "rules": OFFICIAL_RULES,
            "secrets_path": str(PRIMARY_SECRETS_PATH),
        }
