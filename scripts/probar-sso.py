#!/usr/bin/env python3
"""Evidencia U5: inicio de sesión ÚNICO con el usuario de prueba creado por código.

1. Entra al portal de trazabilidad (Azure) por OIDC: Keycloak pide usuario y contraseña.
2. Con la MISMA sesión de Keycloak entra a Zabbix por SAML: ya no se vuelve a pedir la contraseña.

Se ejecuta en hua-mon01: python3 /vagrant/scripts/probar-sso.py
La contraseña se lee de .secrets (nunca del repositorio).
"""
import html
import json
import re
import sys

import requests

USUARIO = "auditor.prueba"
ZABBIX = "http://10.10.150.10:8080"


def secreto(nombre):
    with open("/vagrant/.secrets/secrets.yml", encoding="utf-8") as f:
        for linea in f:
            m = re.match(rf'^{nombre}:\s*"(.*)"\s*$', linea.strip())
            if m:
                return m.group(1)
    sys.exit(f"No se encontró {nombre} en .secrets/secrets.yml")


def accion_formulario(pagina, id_formulario=None):
    patron = rf'<form[^>]*id="{id_formulario}"[^>]*action="([^"]+)"' if id_formulario else r'<form[^>]*action="([^"]+)"'
    m = re.search(patron, pagina, re.S)
    return html.unescape(m.group(1)) if m else None


def campo_oculto(pagina, nombre):
    m = re.search(rf'name="{nombre}"\s+value="([^"]*)"', pagina)
    return html.unescape(m.group(1)) if m else None


with open("/vagrant/.secrets/nube.json", encoding="utf-8") as f:
    PORTAL = json.load(f)["url_portal"]

navegador = requests.Session()  # una sola sesión = un solo navegador (comparte la cookie de Keycloak)

# ---------- 1. Portal (OIDC) ----------
r = navegador.get(f"{PORTAL}/entrar", timeout=30)
accion = accion_formulario(r.text, "kc-form-login")
if not accion:
    sys.exit(f"FALLA: no apareció el formulario de Keycloak (URL final {r.url})")
print(f"[portal] redirigido a Keycloak: {r.url.split('?')[0]}")
r = navegador.post(accion, data={"username": USUARIO, "password": secreto("secreto_usuario_prueba"),
                                 "credentialId": ""}, timeout=30)
nombre = re.search(r"<span>([^<(]+)\(([^)]*)\)", r.text)
if not r.url.endswith("/lotes") or not nombre:
    sys.exit(f"FALLA: el portal no inició sesión (URL final {r.url})")
print(f"[portal] sesión iniciada como '{nombre.group(1).strip()}' sede='{nombre.group(2)}' -> {r.url}")

# ---------- 2. Zabbix (SAML) con la misma sesión de Keycloak ----------
r = navegador.get(f"{ZABBIX}/index_sso.php", timeout=30)
if "kc-form-login" in r.text:
    sys.exit("FALLA: Keycloak volvió a pedir la contraseña (no hay inicio de sesión único)")
saml = campo_oculto(r.text, "SAMLResponse")
if not saml:
    sys.exit(f"FALLA: Keycloak no devolvió una aserción SAML (URL {r.url})")
print("[zabbix] Keycloak emitió la aserción SAML SIN pedir contraseña (sesión única)")
r = navegador.post(accion_formulario(r.text), data={"SAMLResponse": saml,
                                                     "RelayState": campo_oculto(r.text, "RelayState") or ""},
                   timeout=30)
perfil = navegador.get(f"{ZABBIX}/zabbix.php?action=userprofile.edit", timeout=30)
if USUARIO not in perfil.text:
    errores = re.findall(r'class="[^"]*(?:msg-bad|msg-details)[^"]*"[^>]*>(.*?)</', r.text, re.S)
    detalle = " | ".join(html.unescape(re.sub(r"<[^>]+>", "", e)).strip() for e in errores) or r.text[:300]
    sys.exit(f"FALLA: Zabbix no inició sesión como {USUARIO} (URL {r.url}): {detalle}")
print(f"[zabbix] sesión iniciada como '{USUARIO}' -> {r.url}")
print("RESULTADO: SSO OK — el mismo usuario entró a dos servicios con un solo inicio de sesión")
