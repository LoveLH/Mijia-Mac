#!/usr/bin/env python3
"""Newline-delimited JSON-RPC 2.0 bridge between HomePulse (Swift) and mijiaAPI."""

from __future__ import annotations

import json
import os
import re
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

import mijiaAPI as _mijia_api_pkg
import mijiaAPI.apis as _sdk_apis
import mijiaAPI.devices as _sdk_devices
import requests as _requests
from mijiaAPI import (
    DeviceNotFoundError,
    GetDeviceInfoError,
    get_device_info,
    mijiaAPI,
    mijiaDevice,
)
from mijiaAPI.devices import DevAction, DevProp



class _TimeoutRequests:
    """Wrap requests calls with a default timeout for mijiaAPI SDK 5.x."""

    _DEFAULT_TIMEOUT = 15

    def __getattr__(self, name: str) -> Any:
        return getattr(_requests, name)

    def get(self, url: str, **kwargs: Any) -> Any:
        kwargs.setdefault("timeout", self._DEFAULT_TIMEOUT)
        return _requests.get(url, **kwargs)

    def post(self, url: str, **kwargs: Any) -> Any:
        kwargs.setdefault("timeout", self._DEFAULT_TIMEOUT)
        return _requests.post(url, **kwargs)


_sdk_apis.requests = _TimeoutRequests()
_sdk_devices.requests = _TimeoutRequests()

_BATCH_SIZE = 15
_SPEC_WORKERS = 6


# 出厂英文默认名 -> 中文产品名（按 model 查表；用户改过名的设备不走这里）
_MODEL_CN_NAMES = {
    "lemesh.remote.ts6": "情景无线开关 K4",
    "minij.washer.v20": "米家迷你波轮洗衣机 Pro 3kg",
    "midr.watch.k65": "Redmi 手表 2",
    "midjd.fridge.bf12s": "米家冰箱 Pro 双系统法式 513L",
    "zhimi.humidifier.v1": "智米加湿器",
    "lemesh.light.wy02": "WiFi 色温灯 C",
    "xiaomi.aircondition.mc8": "米家空调 1.5匹 变频三级",
    "xiaomi.kettle.mek01": "米家智能电热水瓶 5L",
    "xiaomi.airc.h51h00": "米家空调 1匹 一级能效",
    "hnjc.scales.tzc01": "多锐智能体脂秤",
    "giot.remote.v52kwm": "V5 无线双键开关",
    "cddz.remote.cdwx1": "九号一键无线开关",
    "vchon.sensor_ht.mbs17": "MBoos 温湿度计 MBS-17",
    "cddz.remote.cdwx8": "九号八键无线开关",
}

_CN_NAME_CACHE_PATH = Path.home() / ".config" / "mijia-api" / "cn_names.json"
_cn_name_cache: dict[str, str] | None = None
_cn_name_lock = threading.Lock()


def _official_cn_name(model: str) -> str:
    """官方产品百科接口按 model 查中文产品名，结果落盘缓存（失败也缓存空串）。"""
    global _cn_name_cache
    if not model:
        return ""
    with _cn_name_lock:
        if _cn_name_cache is None:
            try:
                _cn_name_cache = json.loads(_CN_NAME_CACHE_PATH.read_text())
            except Exception:
                _cn_name_cache = {}
        if model in _cn_name_cache:
            return _cn_name_cache[model]
    title = ""
    try:
        resp = _requests.get(
            "https://home.mi.com/cgi-op/api/v1/baike/v2/introduction",
            params={"model": model, "region": "cn"},
            timeout=5,
        )
        data = resp.json()
        if data.get("code") == 0:
            title = str((data.get("data") or {}).get("title") or "")
            title = re.sub(r"(使用)?说明书$", "", title).strip()
    except Exception:
        title = ""
    with _cn_name_lock:
        _cn_name_cache[model] = title
        try:
            _CN_NAME_CACHE_PATH.parent.mkdir(parents=True, exist_ok=True)
            _CN_NAME_CACHE_PATH.write_text(json.dumps(_cn_name_cache, ensure_ascii=False))
        except Exception:
            pass
    return title

def _device_address(did: str) -> tuple[str, int | None]:
    match = re.fullmatch(r"(.+)\.s([0-9]+)", did)
    return (match[1], int(match[2])) if match else (did, None)


def _channel_spec(info: dict, did: str) -> dict:
    _, siid = _device_address(did)
    if siid is None:
        return info
    return {
        **info,
        **{
            key: [
                item
                for item in info.get(key, [])
                if item.get("method", {}).get("siid") == siid
            ]
            for key in ("properties", "actions")
        },
    }


def _device_kinds(model: str, spec_type: str) -> set[str]:
    parts = set(model.lower().split("."))
    match = re.search(r":device:([^:]+):", spec_type or "")
    if match:
        parts.add(match[1].lower())
    return parts


def _is_light(model: str, spec_type: str) -> bool:
    return ":device:light:" in (spec_type or "") or any(
        part in model.lower().split(".") for part in ("light", "lamp", "bulb")
    )


def _is_switch(model: str, spec_type: str) -> bool:
    return ":device:switch:" in (spec_type or "") or ".switch." in model.lower()


def _is_direct_power(model: str, spec_type: str) -> bool:
    return (
        _is_switch(model, spec_type)
        or any(part in model.lower().split(".") for part in ("plug", "outlet"))
        or ":device:outlet:" in (spec_type or "")
    )


def _is_camera(model: str, spec_type: str) -> bool:
    return bool(_device_kinds(model, spec_type) & {"camera", "ip-camera"})


def _is_speaker(model: str, spec_type: str) -> bool:
    kinds = _device_kinds(model, spec_type)
    return "wifispeaker" in model.lower() or bool(kinds & {"speaker", "wifispeaker"})


def _supports_card_power(model: str, spec_type: str, has_channels: bool) -> bool:
    if has_channels:
        return False
    if _is_light(model, spec_type) or _is_direct_power(model, spec_type):
        return True
    return bool(
        _device_kinds(model, spec_type)
        & {
            "television",
            "tv",
            "washer",
            "washing-machine",
            "dryer",
            "air-conditioner",
            "aircondition",
            "airconditioner",
            "fan",
            "air-purifier",
            "airpurifier",
            "purifier",
            "humidifier",
            "dehumidifier",
            "heater",
            "water-heater",
        }
    )


def _is_status_candidate(model: str, spec_type: str) -> bool:
    return bool(
        _device_kinds(model, spec_type)
        & {
            "sensor",
            "temperature-humidity-sensor",
            "temperature-sensor",
            "humidity-sensor",
            "motion",
            "motion-sensor",
            "magnet",
            "contact-sensor",
            "door",
            "door-sensor",
            "occupancy-sensor",
            "occupancy",
            "presence",
            "presence-sensor",
            "human",
            "air-monitor",
            "smoke",
            "smoke-sensor",
            "gas-sensor",
            "water-leak-sensor",
            "waterleak",
            "plant-monitor",
            "plantmonitor",
        }
    )


def _infer_category(model: str, spec_type: str) -> str:
    kinds = _device_kinds(model, spec_type)
    if _is_light(model, spec_type):
        return "light"
    if _is_speaker(model, spec_type):
        return "speaker"
    if _is_camera(model, spec_type):
        return "camera"
    if kinds & {"air-conditioner", "aircondition", "airconditioner"}:
        return "ac"
    if kinds & {"plug", "outlet"}:
        return "plug"
    if _is_switch(model, spec_type):
        return "switch"
    if kinds & {"fan"}:
        return "fan"
    if kinds & {"air-purifier", "airpurifier", "purifier", "humidifier", "dehumidifier"}:
        return "purifier"
    if kinds & {"curtain", "motor"}:
        return "curtain"
    if kinds & {"blanket", "electric-blanket", "heater", "water-heater"}:
        return "heater"
    if kinds & {"vacuum", "robot-vacuum", "sweeping-robot", "sweeper"} or "vacuum" in model.lower():
        return "vacuum"
    if _is_status_candidate(model, spec_type):
        return "sensor"
    return "other"


def _clean_label(description: str | None, fallback: str) -> str:
    text = (description or "").strip()
    if " / " in text:
        zh = text.split(" / ", 1)[1].strip()
        if zh:
            return zh
    if text.startswith("/"):
        zh = text.lstrip("/ ").strip()
        if zh:
            return zh
    return text or fallback


def _light_prop_kind(name: str) -> str | None:
    norm = re.sub(r"-[0-9]+$", "", name.replace("_", "-"))
    return {
        "brightness": "brightness",
        "color-temperature": "color-temperature",
    }.get(norm)


def _extract_light_props(info: dict | None) -> dict[str, dict[str, Any]]:
    if not info:
        return {}
    found: dict[str, dict[str, Any]] = {}
    for prop in info.get("properties", []):
        kind = _light_prop_kind(prop.get("name", ""))
        if not kind:
            continue
        if "w" not in prop.get("rw", ""):
            continue
        if prop.get("type") not in ("uint", "int", "float"):
            continue
        rng = prop.get("range")
        if not rng or len(rng) < 2 or rng[0] >= rng[1]:
            continue
        if kind not in found:
            found[kind] = {
                "name": prop.get("name"),
                "min": rng[0],
                "max": rng[1],
                "step": rng[2] if len(rng) > 2 else 1,
                "method": prop.get("method"),
            }
    return found


_POWER_PROP_NAMES = ("on", "power", "switch", "on-off", "power-switch", "switch-status")


def _is_bool_prop(prop: dict) -> bool:
    kind = str(prop.get("type") or prop.get("format") or "").lower()
    return kind in ("", "bool", "boolean")


def _find_on_method(info: dict | None) -> dict | None:
    """找开关类可写 bool 属性（与详情页主开关同一口径，覆盖所有品类）。"""
    if not info:
        return None
    props = [
        prop
        for prop in info.get("properties", [])
        if "w" in prop.get("rw", "") and prop.get("method") and _is_bool_prop(prop)
    ]
    # 1) 名字命中
    for name in _POWER_PROP_NAMES:
        for prop in props:
            if prop.get("name") == name:
                return prop.get("method")
    # 2) 描述含开关/电源
    for prop in props:
        desc = str(prop.get("description") or "")
        if "开关" in desc or "电源" in desc:
            return prop.get("method")
    # 3) 主服务（siid=2）的第一个可写 bool
    for prop in props:
        if prop.get("method", {}).get("siid") == 2:
            return prop.get("method")
    return None


def _format_metrics(temp: float | None, hum: float | None) -> str | None:
    parts: list[str] = []
    if temp is not None:
        parts.append(f"{temp:.1f}°C")
    if hum is not None:
        parts.append(f"{hum:.0f}%")
    return " · ".join(parts) if parts else None


class BridgeService:
    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._api = self._init_api()
        self._device_index: dict[str, tuple[str, str, str]] = {}
        self._spec_cache: dict[str, dict | None] = {}
        self._device_cache: dict[str, mijiaDevice] = {}
        self._panel_parents: set[str] = set()
        self._vacuum_sweeping: dict[str, bool] = {}
        self._home_ids: dict[str, str] | None = None

    @staticmethod
    def _init_api() -> mijiaAPI:
        try:
            return mijiaAPI()
        except (json.JSONDecodeError, KeyError, TypeError, OSError):
            auth_path = Path.home() / ".config" / "mijia-api" / "auth.json"
            try:
                if auth_path.exists():
                    auth_path.replace(auth_path.with_name("auth.json.corrupt"))
            except OSError:
                pass
            return mijiaAPI()

    def ping(self) -> dict[str, Any]:
        return {
            "ok": True,
            "api_version": getattr(_mijia_api_pkg, "__version__", ""),
            "pid": os.getpid(),
        }

    def login_status(self) -> dict[str, Any]:
        with self._lock:
            try:
                logged_in = bool(self._api.available)
            except Exception:
                logged_in = False
            user_id = str(self._api.auth_data.get("userId") or "") if logged_in else ""
            return {"logged_in": logged_in, "user_id": user_id}

    def qr_login_begin(self) -> dict[str, Any]:
        data = self._api._get_qr_login_data()
        if data.get("refreshed"):
            return {
                "refreshed": True,
                "user_id": str(self._api.auth_data.get("userId") or ""),
            }
        return {
            "refreshed": False,
            "login_url": data.get("loginUrl") or data.get("qr") or "",
            "login_data": data,
        }

    def qr_login_wait(self, login_data: dict[str, Any]) -> dict[str, Any]:
        if not isinstance(login_data, dict):
            raise ValueError("login_data must be an object")
        self._api._complete_qr_login(login_data)
        with self._lock:
            self._device_index.clear()
            self._device_cache.clear()
            self._home_ids = None
            user_id = str(self._api.auth_data.get("userId") or "")
            return {"logged_in": bool(self._api.available), "user_id": user_id}

    def logout(self) -> dict[str, Any]:
        with self._lock:
            auth_path = self._api.auth_data_path
            try:
                auth_path.unlink(missing_ok=True)
            except OSError as exc:
                raise RuntimeError(f"移除登录文件失败: {exc}") from exc
            session = getattr(self._api, "session", None)
            if session is not None:
                session.close()
            self._api.auth_data.clear()
            self._api = mijiaAPI(auth_data_path=str(auth_path))
            self._device_index.clear()
            self._device_cache.clear()
            self._panel_parents.clear()
            self._home_ids = None
            return {"ok": True}

    def _fetch_spec(self, spec_type: str, cache_dir: Path) -> dict | None:
        if not spec_type:
            return None
        try:
            return get_device_info(spec_type, cache_path=cache_dir)
        except Exception:
            return None

    def _refresh_device_index(self) -> None:
        all_devices = self._api.get_devices_list() + self._api.get_shared_devices_list()
        with self._lock:
            for d in all_devices:
                self._device_index[str(d["did"])] = (
                    d.get("model", ""),
                    d.get("spec_type") or "",
                    d.get("name", ""),
                )
            self._panel_parents = {
                _device_address(str(d["did"]))[0]
                for d in all_devices
                if _device_address(str(d["did"]))[1] is not None
                and _is_switch(d.get("model", ""), d.get("spec_type") or "")
            }

    def _specs_for(self, dids: list[str]) -> dict[str, dict | None]:
        if any(d not in self._device_index for d in dids):
            self._refresh_device_index()

        result: dict[str, dict | None] = {}
        to_fetch: list[str] = []
        with self._lock:
            for did in dids:
                spec_type = self._device_index.get(did, ("", "", ""))[1]
                if not spec_type:
                    result[did] = None
                elif spec_type in self._spec_cache:
                    result[did] = self._spec_cache[spec_type]
                else:
                    to_fetch.append(spec_type)
        to_fetch = list(dict.fromkeys(to_fetch))

        if to_fetch:
            cache_dir = self._api.auth_data_path.parent
            with ThreadPoolExecutor(max_workers=min(_SPEC_WORKERS, len(to_fetch))) as pool:
                fetched = list(pool.map(lambda st: self._fetch_spec(st, cache_dir), to_fetch))
            with self._lock:
                for st, spec in zip(to_fetch, fetched):
                    self._spec_cache[st] = spec
                for did in dids:
                    if did not in result:
                        st = self._device_index.get(did, ("", "", ""))[1]
                        result[did] = self._spec_cache.get(st)

        return {
            did: _channel_spec(info, did) if info else None
            for did, info in result.items()
        }

    def list_devices(self) -> dict[str, Any]:
        homes = self._api.get_homes_list()
        raw_devices = self._api.get_devices_list() + self._api.get_shared_devices_list()
        # 去重：同一 did 在家庭列表与共享列表各出现一次时保留先到者（家庭版名字为用户改名）
        seen_dids: set[str] = set()
        devices = []
        for d in raw_devices:
            did = str(d["did"])
            if did in seen_dids:
                continue
            seen_dids.add(did)
            devices.append(d)
        name_by_did = {str(d["did"]): str(d.get("name") or "") for d in devices}

        def _has_cjk(text: str) -> bool:
            return any("\u4e00" <= ch <= "\u9fff" for ch in text)

        def _display_name(d: dict) -> str:
            name = str(d.get("name") or d["did"])
            if _has_cjk(name):
                return name
            cn = _official_cn_name(str(d.get("model") or "")) or _MODEL_CN_NAMES.get(
                str(d.get("model") or "")
            )
            if cn:
                suffix = re.search(r"\s(\d+)$", name)
                return f"{cn} {suffix[1]}" if suffix else cn
            # 英文名多为拆分子设备（开关通道等），手机上显示的是父设备中文名
            parent, ch = _device_address(str(d["did"]))
            parent_name = name_by_did.get(parent, "")
            if parent != str(d["did"]) and _has_cjk(parent_name):
                return f"{parent_name}·开关{ch}" if ch is not None else parent_name
            return name

        location: dict[str, tuple[str, str]] = {}
        home_names: list[str] = []
        home_id_map: dict[str, str] = {}
        for home in homes:
            hname = str(home.get("name") or "")
            hid = str(home.get("id") or "")
            if hname:
                home_names.append(hname)
                home_id_map[hname] = hid
            for room in home.get("roomlist", []) or []:
                rname = str(room.get("name") or "未分配")
                for did in room.get("dids", []) or []:
                    location[str(did)] = (hname or "未知", rname)

        with self._lock:
            self._home_ids = home_id_map

        raw_dids = [str(d["did"]) for d in devices]
        channels_by_parent: dict[str, list[str]] = {}
        for d in devices:
            did = str(d["did"])
            model = d.get("model", "")
            spec_type = d.get("spec_type") or ""
            with self._lock:
                self._device_index[did] = (model, spec_type, d.get("name", ""))
            parent, ch = _device_address(did)
            if ch is not None and _is_switch(model, spec_type):
                channels_by_parent.setdefault(parent, []).append(did)

        with self._lock:
            self._panel_parents = set(channels_by_parent.keys())

        candidate_dids = [
            str(d["did"])
            for d in devices
            if (d.get("spec_type") or "").strip()
        ]
        specs = self._specs_for(candidate_dids) if candidate_dids else {}

        items: list[dict[str, Any]] = []
        room_set: list[str] = []
        seen_rooms: set[str] = set()

        for d in devices:
            did = str(d["did"])
            model = d.get("model", "")
            spec_type = d.get("spec_type") or ""
            home_name, room_name = location.get(did, ("未知", "未分配"))
            if room_name not in seen_rooms:
                seen_rooms.add(room_name)
                room_set.append(room_name)

            channels = channels_by_parent.get(did, [])
            spec = specs.get(did)
            on_method = _find_on_method(spec) if spec and not channels else None
            category = _infer_category(model, spec_type)
            can_power = bool(
                not channels
                and not _is_status_candidate(model, spec_type)
                and (
                    on_method is not None
                    or category
                    in {"light", "ac", "plug", "switch", "fan", "purifier", "heater"}
                )
            )
            light_props = _extract_light_props(spec) if _is_light(model, spec_type) else {}
            has_detail = bool(
                spec is not None
                and not channels
                and (spec.get("properties") or spec.get("actions"))
            )

            has_metrics = False
            if spec:
                for p in spec.get("properties", []):
                    if "r" in p.get("rw", "") and p.get("name") in (
                        "temperature",
                        "relative-humidity",
                        "humidity",
                    ):
                        has_metrics = True
                        break

            items.append(
                {
                    "did": did,
                    "name": _display_name(d),
                    "model": model,
                    "home_name": home_name,
                    "room_name": room_name,
                    "online": bool(d.get("isOnline", False)),
                    "spec_type": spec_type,
                    "category": category,
                    "can_power": can_power,
                    "is_light": _is_light(model, spec_type),
                    "has_light_controls": bool(light_props),
                    "has_detail": has_detail,
                    "light_props": {
                        k: {"min": v["min"], "max": v["max"], "step": v["step"]}
                        for k, v in light_props.items()
                    },
                    "is_speaker": _is_speaker(model, spec_type),
                    "has_metrics": has_metrics,
                    "switch_channels": channels,
                }
            )

        items.sort(key=lambda x: (x["home_name"], x["room_name"], x["name"]))
        return {
            "devices": items,
            "homes": list(dict.fromkeys(home_names)),
            "rooms": room_set,
        }

    def power_states(self, dids: list[str]) -> dict[str, Any]:
        if not dids:
            return {"states": {}}
        if any(did not in self._device_index for did in dids):
            self._refresh_device_index()
        spec_map = self._specs_for(dids)
        queries: list[dict[str, Any]] = []
        result: dict[str, bool | None] = dict.fromkeys(dids)
        targets: dict[tuple, list[str]] = {}

        for did in dids:
            info = spec_map.get(did)
            method = (
                _find_on_method(info)
                if info and did not in self._panel_parents
                else None
            )
            if method is None:
                result[did] = None
            else:
                hardware = _device_address(did)[0]
                key = (hardware, method["siid"], method["piid"])
                if key not in targets:
                    queries.append({"did": hardware, **method})
                targets.setdefault(key, []).append(did)

        for start in range(0, len(queries), _BATCH_SIZE):
            batch = queries[start : start + _BATCH_SIZE]
            rets = self._api.get_devices_prop(batch)
            for item in rets:
                key = (str(item.get("did")), item.get("siid"), item.get("piid"))
                val = (
                    bool(item["value"])
                    if item.get("code") == 0 and "value" in item
                    else None
                )
                for did in targets.get(key, []):
                    result[did] = val

        return {"states": result}

    def read_metrics(self, dids: list[str]) -> dict[str, Any]:
        if not dids:
            return {"metrics": {}}
        spec_map = self._specs_for(dids)
        queries: list[dict[str, Any]] = []
        key_to_metric: dict[tuple, tuple[str, str]] = {}

        for did in dids:
            info = spec_map.get(did)
            if not info:
                continue
            found: dict[str, dict[str, Any]] = {}
            for prop in info.get("properties", []):
                name = prop.get("name")
                metric = (
                    "temperature"
                    if name == "temperature"
                    else "humidity"
                    if name in ("relative-humidity", "humidity")
                    else None
                )
                if metric and "r" in prop.get("rw", "") and metric not in found:
                    found[metric] = prop["method"]
            hardware = _device_address(did)[0]
            for metric, method in found.items():
                queries.append({"did": hardware, **method})
                key_to_metric[(hardware, method["siid"], method["piid"])] = (did, metric)

        temps: dict[str, float] = {}
        hums: dict[str, float] = {}
        for start in range(0, len(queries), _BATCH_SIZE):
            batch = queries[start : start + _BATCH_SIZE]
            try:
                rets = self._api.get_devices_prop(batch)
            except Exception:
                return {"metrics": {}}
            for item in rets:
                entry = key_to_metric.get(
                    (str(item.get("did")), item.get("siid"), item.get("piid"))
                )
                if entry is None or item.get("code") != 0:
                    continue
                did, metric = entry
                try:
                    value = float(item["value"])
                except (KeyError, TypeError, ValueError):
                    continue
                if metric == "temperature":
                    temps[did] = value
                else:
                    hums[did] = value

        metrics = {
            did: fmt
            for did in dids
            if (fmt := _format_metrics(temps.get(did), hums.get(did))) is not None
        }
        return {"metrics": metrics}

    def set_power(self, did: str, on: bool) -> dict[str, Any]:
        if did not in self._device_index:
            self._refresh_device_index()
        if did in self._panel_parents:
            raise RuntimeError("多路面板本体不支持直接开关")
        info = self._specs_for([did]).get(did)
        method = _find_on_method(info)
        if method is None:
            raise RuntimeError("设备不支持开关控制")
        hardware = _device_address(did)[0]
        rets = self._api.set_devices_prop([{"did": hardware, **method, "value": bool(on)}])
        items = rets if isinstance(rets, list) else [rets]
        for item in items:
            if isinstance(item, dict) and item.get("code") not in (0, 1):
                raise RuntimeError(
                    f"设置失败（{item.get('message', '未知错误')}，错误码 {item.get('code')}）"
                )
        return {"did": did, "on": bool(on)}

    def toggle_power(self, did: str) -> dict[str, Any]:
        current = self.power_states([did])["states"].get(did)
        if current is None:
            raise RuntimeError("设备不支持开关控制或已离线")
        new_state = not current
        return self.set_power(did, new_state)

    def get_light_state(self, did: str) -> dict[str, Any]:
        info = self._specs_for([did]).get(did)
        props = _extract_light_props(info)
        hardware = _device_address(did)[0]
        queries: list[dict[str, Any]] = []
        key_to_kind: dict[tuple, str] = {}
        on_method = _find_on_method(info)
        if on_method:
            queries.append({"did": hardware, **on_method})
            key_to_kind[(hardware, on_method["siid"], on_method["piid"])] = "on"
        for kind, meta in props.items():
            method = meta["method"]
            queries.append({"did": hardware, **method})
            key_to_kind[(hardware, method["siid"], method["piid"])] = kind

        values: dict[str, Any] = {}
        if queries:
            rets = self._api.get_devices_prop(queries)
            for item in rets:
                kind = key_to_kind.get(
                    (str(item.get("did")), item.get("siid"), item.get("piid"))
                )
                if kind and item.get("code") == 0 and "value" in item:
                    values[kind] = item["value"]

        out: dict[str, Any] = {
            "did": did,
            "on": bool(values["on"]) if "on" in values else None,
            "brightness": None,
            "color_temperature": None,
        }
        if "brightness" in props:
            meta = props["brightness"]
            out["brightness"] = {
                "value": values.get("brightness", meta["min"]),
                "min": meta["min"],
                "max": meta["max"],
                "step": meta["step"],
            }
        if "color-temperature" in props:
            meta = props["color-temperature"]
            out["color_temperature"] = {
                "value": values.get("color-temperature", meta["min"]),
                "min": meta["min"],
                "max": meta["max"],
                "step": meta["step"],
            }
        return out

    def set_light_prop(self, did: str, prop: str, value: int) -> dict[str, Any]:
        info = self._specs_for([did]).get(did)
        props = _extract_light_props(info)
        if prop not in props:
            raise RuntimeError(f"设备不支持灯光属性: {prop}")
        meta = props[prop]
        clamped = max(meta["min"], min(meta["max"], int(value)))
        hardware = _device_address(did)[0]
        rets = self._api.set_devices_prop(
            [{"did": hardware, **meta["method"], "value": clamped}]
        )
        items = rets if isinstance(rets, list) else [rets]
        for item in items:
            if isinstance(item, dict) and item.get("code") not in (0, 1):
                raise RuntimeError(
                    f"调节灯光失败（{item.get('message', '未知错误')}，错误码 {item.get('code')}）"
                )
        return {"did": did, "prop": prop, "value": clamped}

    def get_device_detail(self, did: str) -> dict[str, Any]:
        if did not in self._device_index:
            self._refresh_device_index()
        model, spec_type, name = self._device_index.get(did, ("", "", ""))
        if not spec_type:
            raise RuntimeError("该设备无公开的功能规格")
        info = self._specs_for([did]).get(did)
        if not info:
            raise RuntimeError("未能获取设备规格信息")

        hardware = _device_address(did)[0]
        queries: list[dict[str, Any]] = []
        seen_methods: set[tuple[int, int]] = set()
        raw_props = info.get("properties", []) or []

        for prop in raw_props:
            method = prop.get("method") or {}
            siid = method.get("siid")
            piid = method.get("piid")
            if siid is None or piid is None:
                continue
            if "r" in (prop.get("rw") or "") and (siid, piid) not in seen_methods:
                seen_methods.add((siid, piid))
                queries.append({"did": hardware, "siid": siid, "piid": piid})

        values: dict[tuple[int, int], Any] = {}
        for start in range(0, len(queries), _BATCH_SIZE):
            batch = queries[start : start + _BATCH_SIZE]
            try:
                rets = self._api.get_devices_prop(batch)
                for item in rets:
                    if item.get("code") == 0 and "value" in item:
                        values[(int(item["siid"]), int(item["piid"]))] = item["value"]
            except Exception:
                pass

        props_out: list[dict[str, Any]] = []
        for prop in raw_props:
            method = prop.get("method") or {}
            siid = method.get("siid")
            piid = method.get("piid")
            if siid is None or piid is None:
                continue
            rw = prop.get("rw") or ""
            prop_name = prop.get("name") or ""
            label = _clean_label(prop.get("description"), prop_name)
            raw_vlist = prop.get("value-list") or []
            vlist = [
                {
                    "value": opt.get("value"),
                    "label": str(opt.get("desc_zh_cn") or opt.get("description") or opt.get("value")),
                }
                for opt in raw_vlist
                if isinstance(opt, dict) and "value" in opt
            ]
            props_out.append(
                {
                    "name": prop_name,
                    "label": label,
                    "siid": int(siid),
                    "piid": int(piid),
                    "type": prop.get("type") or "",
                    "readable": "r" in rw,
                    "writable": "w" in rw,
                    "value": values.get((int(siid), int(piid))),
                    "range": prop.get("range"),
                    "value_list": vlist,
                }
            )

        actions_out = [
            {
                "name": act.get("name") or "",
                "label": _clean_label(act.get("description"), act.get("name") or ""),
                "siid": int(act["method"]["siid"]),
                "aiid": int(act["method"]["aiid"]),
            }
            for act in (info.get("actions") or [])
            if isinstance(act.get("method"), dict)
            and "siid" in act["method"]
            and "aiid" in act["method"]
        ]
        return {
            "did": did,
            "name": name or info.get("name", did),
            "model": model,
            "properties": props_out,
            "actions": actions_out,
        }

    def set_device_prop(self, did: str, siid: int, piid: int, value: Any) -> dict[str, Any]:
        if did not in self._device_index:
            self._refresh_device_index()
        if did in self._panel_parents:
            raise RuntimeError("多路面板本体不支持直接控制")
        hardware = _device_address(did)[0]
        rets = self._api.set_devices_prop(
            [{"did": hardware, "siid": int(siid), "piid": int(piid), "value": value}]
        )
        items = rets if isinstance(rets, list) else [rets]
        for item in items:
            if isinstance(item, dict) and item.get("code") not in (0, 1):
                raise RuntimeError(
                    f"设置失败（{item.get('message', '未知错误')}，错误码 {item.get('code')}）"
                )
        return {"did": did, "siid": int(siid), "piid": int(piid), "value": value}

    def _home_ids_map(self) -> dict[str, str]:
        if self._home_ids is None:
            homes = self._api.get_homes_list()
            self._home_ids = {
                str(h.get("name") or ""): str(h.get("id") or "") for h in homes
            }
        return self._home_ids

    def list_scenes(self, home_name: str | None = None) -> dict[str, Any]:
        home_ids = self._home_ids_map()
        home_id: str | None = None
        if home_name:
            home_id = home_ids.get(home_name)
            if not home_id:
                return {"scenes": []}
        scenes = self._api.get_scenes_list(home_id)
        id_to_name = {v: k for k, v in home_ids.items()}
        items = [
            {
                "scene_id": str(s.get("scene_id") or ""),
                "name": str(s.get("name") or "未命名场景"),
                "home_id": str(s.get("home_id") or home_id or ""),
                "home_name": id_to_name.get(str(s.get("home_id") or home_id or ""), ""),
            }
            for s in scenes
        ]
        return {"scenes": items}

    def run_scene(self, scene_id: str, home_id: str) -> dict[str, Any]:
        ok = self._api.run_scene(scene_id, home_id)
        if not ok:
            raise RuntimeError("执行场景失败")
        return {"ok": True, "scene_id": scene_id}

    def _get_device(self, did: str) -> mijiaDevice:
        with self._lock:
            cached = self._device_cache.get(did)
            if cached is not None:
                return cached
        if did not in self._device_index:
            self._refresh_device_index()
        model, spec_type, name = self._device_index.get(did, ("", "", ""))
        if not spec_type:
            raise RuntimeError("该设备无公开规格")
        try:
            if _device_address(did)[1] is not None:
                dev = self._build_shared_device(did)
            else:
                dev = mijiaDevice(self._api, did=did)
        except DeviceNotFoundError:
            dev = self._build_shared_device(did)
        except GetDeviceInfoError as exc:
            raise RuntimeError("该设备无公开规格") from exc
        with self._lock:
            self._device_cache[did] = dev
        return dev

    def _build_shared_device(self, did: str) -> mijiaDevice:
        model, spec_type, name = self._device_index.get(did, ("", "", ""))
        dev_info = get_device_info(spec_type, cache_path=self._api.auth_data_path.parent)
        dev_info = _channel_spec(dev_info, did)
        dev = mijiaDevice.__new__(mijiaDevice)
        dev.api = self._api
        dev.did = _device_address(did)[0]
        dev.model = model
        dev.name = name or dev_info.get("name", did)
        dev.sleep_time = 0.5
        prop_list: dict[str, DevProp] = {}
        for prop in dev_info.get("properties", []):
            prop_obj = DevProp(prop)
            prop_list[prop["name"]] = prop_obj
            if "-" in prop["name"]:
                prop_list[prop["name"].replace("-", "_")] = prop_obj
        dev.prop_list = prop_list
        dev.action_list = {
            act["name"]: DevAction(act) for act in dev_info.get("actions", [])
        }
        return dev

    def run_action(self, did: str, siid: int, aiid: int) -> dict[str, Any]:
        info = self._specs_for([did]).get(did) or {}
        name = next(
            (
                str(a.get("name"))
                for a in info.get("actions", []) or []
                if (a.get("method") or {}).get("siid") == int(siid)
                and (a.get("method") or {}).get("aiid") == int(aiid)
            ),
            None,
        )
        if not name:
            raise RuntimeError("未找到该动作")
        dev = self._get_device(did)
        dev.run_action(name)
        return {"ok": True, "did": did}

    def _vacuum_state_label(self, did: str, info: dict) -> str:
        hardware = _device_address(did)[0]
        for prop in info.get("properties", []) or []:
            vlist = prop.get("value-list") or []
            if not vlist:
                continue
            labels = {
                opt.get("value"): str(
                    opt.get("desc_zh_cn") or opt.get("description") or ""
                )
                for opt in vlist
                if isinstance(opt, dict)
            }
            joined = " ".join(labels.values()).lower()
            if not any(
                k in joined
                for k in ("清扫", "扫地", "sweep", "clean", "回充", "charging", "dock")
            ):
                continue
            method = prop.get("method") or {}
            if "siid" not in method:
                continue
            try:
                rets = self._api.get_devices_prop([{"did": hardware, **method}])
                value = (rets[0] or {}).get("value") if rets else None
                label = labels.get(value, "")
                if label:
                    return label
            except Exception:
                continue
        return ""

    def vacuum_states(self, dids: list[str]) -> dict[str, Any]:
        states: dict[str, str] = {}
        for did in dids:
            info = self._specs_for([did]).get(did)
            if info:
                label = self._vacuum_state_label(did, info)
                if label:
                    states[did] = label
        return {"states": states}

    def vacuum_toggle(self, did: str) -> dict[str, Any]:
        """扫地机器人卡片点按：清扫中→回充，否则→开始清扫。"""
        if did not in self._device_index:
            self._refresh_device_index()
        info = self._specs_for([did]).get(did)
        if not info:
            raise RuntimeError("未能获取设备规格信息")
        actions = {
            str(a.get("name") or ""): a.get("method") or {}
            for a in info.get("actions", []) or []
        }

        def find(*keys: str) -> dict | None:
            for name, method in actions.items():
                if any(k in name for k in keys) and "siid" in method:
                    return method
            return None

        # 读状态判断是否正在清扫：扫全部带 value-list 的状态属性，中英文标签都认
        sweeping: bool | None = None
        hardware = _device_address(did)[0]
        for prop in info.get("properties", []) or []:
            vlist = prop.get("value-list") or []
            if not vlist:
                continue
            labels = {
                opt.get("value"): str(
                    opt.get("desc_zh_cn") or opt.get("description") or ""
                )
                for opt in vlist
                if isinstance(opt, dict)
            }
            joined = " ".join(labels.values()).lower()
            if not any(
                k in joined
                for k in ("清扫", "扫地", "sweep", "clean", "回充", "charging", "dock")
            ):
                continue
            method = prop.get("method") or {}
            if "siid" not in method:
                continue
            try:
                rets = self._api.get_devices_prop([{"did": hardware, **method}])
                value = (rets[0] or {}).get("value") if rets else None
                label = labels.get(value, "").lower()
                if label:
                    sweeping = any(
                        k in label
                        for k in ("清扫", "扫地", "拖地", "sweep", "cleaning", "working")
                    ) and not any(
                        k in label for k in ("暂停", "pause", "回充", "充电", "charg", "dock", "待机", "idle", "sleep")
                    )
                    break
            except Exception:
                continue
        if sweeping is None:
            # 状态读不到时用本地记忆（上次点按的结果）兜底
            sweeping = self._vacuum_sweeping.get(did, False)

        if sweeping:
            method = find("return", "charge", "dock", "pause", "stop")
            verb = "已开始回充"
        else:
            method = find("start-sweep", "start", "sweep")
            verb = "已开始清扫"
        if not method:
            raise RuntimeError("该扫地机器人无可用的清扫/回充动作")
        self.run_action(did, method["siid"], method["aiid"])
        self._vacuum_sweeping[did] = not sweeping
        return {"ok": True, "did": did, "message": verb}

    def speaker_command(self, did: str, text: str) -> dict[str, Any]:
        cleaned = (text or "").strip()
        if not cleaned:
            raise ValueError("指令不能为空")
        dev = self._get_device(did)
        dev.run_action("execute-text-directive", _in=[cleaned, 0])
        return {"ok": True, "did": did}


def main() -> int:
    service = BridgeService()
    write_lock = threading.Lock()
    executor = ThreadPoolExecutor(max_workers=6)

    def send(payload: dict[str, Any]) -> None:
        line = json.dumps(payload, ensure_ascii=False)
        with write_lock:
            sys.stdout.write(line + "\n")
            sys.stdout.flush()

    def handle_request(req: dict[str, Any]) -> None:
        req_id = req.get("id")
        method = req.get("method")
        params = req.get("params") or {}
        try:
            if method == "ping":
                res = service.ping()
            elif method == "login_status":
                res = service.login_status()
            elif method == "qr_login_begin":
                res = service.qr_login_begin()
            elif method == "qr_login_wait":
                res = service.qr_login_wait(params.get("login_data"))
            elif method == "logout":
                res = service.logout()
            elif method == "list_devices":
                res = service.list_devices()
            elif method == "power_states":
                res = service.power_states(params.get("dids") or [])
            elif method == "read_metrics":
                res = service.read_metrics(params.get("dids") or [])
            elif method == "set_power":
                res = service.set_power(params["did"], params["on"])
            elif method == "toggle_power":
                res = service.toggle_power(params["did"])
            elif method == "get_light_state":
                res = service.get_light_state(params["did"])
            elif method == "set_light_prop":
                res = service.set_light_prop(params["did"], params["prop"], params["value"])
            elif method == "get_device_detail":
                res = service.get_device_detail(params["did"])
            elif method == "set_device_prop":
                res = service.set_device_prop(
                    params["did"], params["siid"], params["piid"], params["value"]
                )
            elif method == "list_scenes":
                res = service.list_scenes(params.get("home_name"))
            elif method == "run_scene":
                res = service.run_scene(params["scene_id"], params["home_id"])
            elif method == "run_action":
                res = service.run_action(params["did"], params["siid"], params["aiid"])
            elif method == "vacuum_states":
                res = service.vacuum_states(params.get("dids") or [])
            elif method == "vacuum_toggle":
                res = service.vacuum_toggle(params["did"])
            elif method == "speaker_command":
                res = service.speaker_command(params["did"], params["text"])
            else:
                raise ValueError(f"Unknown method: {method}")
            send({"id": req_id, "result": res})
        except Exception as exc:
            send({"id": req_id, "error": {"message": str(exc) or exc.__class__.__name__}})

    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except json.JSONDecodeError as exc:
            send({"id": None, "error": {"message": f"Invalid JSON: {exc}"}})
            continue
        executor.submit(handle_request, req)

    executor.shutdown(wait=False)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
