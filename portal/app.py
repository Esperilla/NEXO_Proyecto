"""Portal de trazabilidad de lotes — Grupo Sierra Verde Agroindustrial.

- /consulta?codigo=SV-2026-0001  Consulta pública de un lote (la que escanea un cliente desde el QR)
- /lotes                         Gestión de lotes y eventos (requiere inicio de sesión único con Keycloak)
- /salud                         Estado del servicio y de la base de datos (monitoreo y pruebas de carga)
"""
import os
import random
from datetime import date, timedelta

from authlib.integrations.flask_client import OAuth
from flask import Flask, abort, jsonify, redirect, render_template_string, request, session, url_for
from psycopg import sql
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool
from werkzeug.middleware.proxy_fix import ProxyFix

app = Flask(__name__)
app.wsgi_app = ProxyFix(app.wsgi_app, x_proto=1, x_host=1)
app.config.update(
    SECRET_KEY=os.environ["FLASK_SECRET"],
    SESSION_COOKIE_SECURE=True,
    SESSION_COOKIE_HTTPONLY=True,
    SESSION_COOKIE_SAMESITE="Lax",
)

pool = ConnectionPool(os.environ["DATABASE_URL"], min_size=2, max_size=10, kwargs={"row_factory": dict_row})

oauth = OAuth(app)
oauth.register(
    "keycloak",
    client_id=os.environ["OIDC_CLIENT_ID"],
    client_secret=os.environ["OIDC_CLIENT_SECRET"],
    server_metadata_url=os.environ["OIDC_ISSUER"] + "/.well-known/openid-configuration",
    client_kwargs={"scope": "openid email profile"},
)

ESQUEMA = """
CREATE TABLE IF NOT EXISTS lotes (
  id SERIAL PRIMARY KEY,
  codigo TEXT UNIQUE NOT NULL,
  producto TEXT NOT NULL,
  origen TEXT NOT NULL,
  fecha_cosecha DATE NOT NULL,
  estado TEXT NOT NULL DEFAULT 'En proceso',
  creado_por TEXT NOT NULL DEFAULT 'sistema',
  creado_en TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS eventos (
  id SERIAL PRIMARY KEY,
  lote_id INTEGER NOT NULL REFERENCES lotes(id) ON DELETE CASCADE,
  etapa TEXT NOT NULL,
  descripcion TEXT NOT NULL,
  ubicacion TEXT NOT NULL,
  registrado_por TEXT NOT NULL DEFAULT 'sistema',
  fecha TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS eventos_lote_idx ON eventos(lote_id);
"""

PRODUCTOS = ["Café pergamino", "Café verde de altura", "Caña de azúcar", "Limón persa", "Chayote", "Naranja valencia"]
SEDES = ["Xalapa", "Coatepec", "Huatusco", "Córdoba"]
ETAPAS = [("Cosecha", "Recepción en finca"), ("Beneficio", "Lavado y secado"), ("Calidad", "Muestreo y catación"),
          ("Empaque", "Etiquetado y sellado"), ("Embarque", "Salida a distribución")]


def inicializar_bd():
    """Crea el esquema, el rol de respaldo de solo lectura y datos de ejemplo si la BD está vacía."""
    with pool.connection() as c:
        # Varios procesos de gunicorn arrancan a la vez: un candado evita sembrar datos dos veces
        c.execute("SELECT pg_advisory_xact_lock(2026)")
        c.execute(ESQUEMA)
        clave = os.environ.get("RESPALDO_DB_PASSWORD")
        if clave:
            existe = c.execute("SELECT 1 FROM pg_roles WHERE rolname = 'respaldo'").fetchone()
            orden = sql.SQL("ALTER" if existe else "CREATE")
            c.execute(sql.SQL("{} ROLE respaldo WITH LOGIN PASSWORD {}").format(orden, sql.Literal(clave)))
            c.execute("GRANT pg_read_all_data TO respaldo")
        if c.execute("SELECT count(*) AS n FROM lotes").fetchone()["n"] == 0:
            rnd = random.Random(2026)
            for i in range(1, 201):
                lote = c.execute(
                    "INSERT INTO lotes (codigo, producto, origen, fecha_cosecha, estado) VALUES (%s,%s,%s,%s,%s) RETURNING id",
                    (f"SV-2026-{i:04d}", rnd.choice(PRODUCTOS), rnd.choice(SEDES),
                     date(2026, 1, 1) + timedelta(days=rnd.randint(0, 300)), rnd.choice(["En proceso", "Liberado", "Embarcado"])),
                ).fetchone()
                for etapa, desc in ETAPAS[: rnd.randint(2, 5)]:
                    c.execute("INSERT INTO eventos (lote_id, etapa, descripcion, ubicacion) VALUES (%s,%s,%s,%s)",
                              (lote["id"], etapa, desc, rnd.choice(SEDES)))


BASE = """<!doctype html><html lang="es"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Trazabilidad · Sierra Verde</title>
<style>
 body{font-family:system-ui,sans-serif;margin:0;background:#f4f7f2;color:#1d2b1f}
 header{background:#1f5130;color:#fff;padding:14px 20px;display:flex;justify-content:space-between;align-items:center}
 header a{color:#fff} main{max-width:900px;margin:20px auto;padding:0 16px}
 table{width:100%;border-collapse:collapse;background:#fff} td,th{padding:8px;border-bottom:1px solid #dde5da;text-align:left}
 .tarjeta{background:#fff;padding:16px;border-radius:8px;margin-bottom:16px;box-shadow:0 1px 3px #0001}
 input,select{padding:6px;margin:4px 0} button{background:#1f5130;color:#fff;border:0;padding:8px 14px;border-radius:6px}
 .pie{color:#6b7b6d;font-size:12px;text-align:center;margin:30px 0}
</style></head><body>
<header><b>Grupo Sierra Verde · Portal de trazabilidad</b>
<span>{% if usuario %}{{ usuario.nombre }} ({{ usuario.sede or 'sin sede' }}) · <a href="/lotes">Lotes</a> · <a href="/salir">Salir</a>
{% else %}<a href="/entrar">Iniciar sesión (SSO)</a>{% endif %}</span></header>
<main>{{ contenido|safe }}</main>
<div class="pie">Servido desde Azure · NEXO como Código</div></body></html>"""


def pagina(plantilla, **datos):
    contenido = render_template_string(plantilla, **datos)
    return render_template_string(BASE, contenido=contenido, usuario=session.get("usuario"))


def requiere_sesion():
    if "usuario" not in session:
        abort(redirect(url_for("entrar")))


@app.get("/")
def inicio():
    return pagina("""<div class="tarjeta"><h2>Consulta la trazabilidad de tu producto</h2>
    <form action="/consulta"><input name="codigo" placeholder="SV-2026-0001" required> <button>Consultar</button></form></div>""")


@app.get("/consulta")
def consulta():
    codigo = request.args.get("codigo", "").strip().upper()
    with pool.connection() as c:
        lote = c.execute("SELECT * FROM lotes WHERE codigo = %s", (codigo,)).fetchone()
        eventos = c.execute("SELECT * FROM eventos WHERE lote_id = %s ORDER BY fecha", (lote["id"],)).fetchall() if lote else []
    if not lote:
        return pagina("<div class='tarjeta'>No existe el lote <b>{{ c }}</b>.</div>", c=codigo), 404
    return pagina("""<div class="tarjeta"><h2>Lote {{ l.codigo }}</h2>
    <p>{{ l.producto }} · origen {{ l.origen }} · cosecha {{ l.fecha_cosecha }} · <b>{{ l.estado }}</b></p></div>
    <table><tr><th>Fecha</th><th>Etapa</th><th>Descripción</th><th>Ubicación</th></tr>
    {% for e in ev %}<tr><td>{{ e.fecha.strftime('%Y-%m-%d %H:%M') }}</td><td>{{ e.etapa }}</td><td>{{ e.descripcion }}</td><td>{{ e.ubicacion }}</td></tr>{% endfor %}
    </table>""", l=lote, ev=eventos)


@app.get("/lotes")
def lotes():
    requiere_sesion()
    with pool.connection() as c:
        filas = c.execute("SELECT * FROM lotes ORDER BY id DESC LIMIT 50").fetchall()
    return pagina("""<div class="tarjeta"><h3>Registrar lote</h3><form method="post" action="/lotes">
    <input name="codigo" placeholder="SV-2026-0999" required>
    <select name="producto">{% for p in productos %}<option>{{ p }}</option>{% endfor %}</select>
    <select name="origen">{% for s in sedes %}<option>{{ s }}</option>{% endfor %}</select>
    <input type="date" name="fecha_cosecha" required> <button>Guardar</button></form></div>
    <table><tr><th>Código</th><th>Producto</th><th>Origen</th><th>Estado</th><th>Registró</th></tr>
    {% for l in filas %}<tr><td><a href="/consulta?codigo={{ l.codigo }}">{{ l.codigo }}</a></td><td>{{ l.producto }}</td>
    <td>{{ l.origen }}</td><td>{{ l.estado }}</td><td>{{ l.creado_por }}</td></tr>{% endfor %}</table>""",
                  filas=filas, productos=PRODUCTOS, sedes=SEDES)


@app.post("/lotes")
def crear_lote():
    requiere_sesion()
    f = request.form
    with pool.connection() as c:
        lote = c.execute(
            "INSERT INTO lotes (codigo, producto, origen, fecha_cosecha, creado_por) VALUES (%s,%s,%s,%s,%s) "
            "ON CONFLICT (codigo) DO NOTHING RETURNING id",
            (f["codigo"].strip().upper(), f["producto"], f["origen"], f["fecha_cosecha"], session["usuario"]["usuario"]),
        ).fetchone()
        if lote:
            c.execute("INSERT INTO eventos (lote_id, etapa, descripcion, ubicacion, registrado_por) VALUES (%s,'Registro','Alta en el portal',%s,%s)",
                      (lote["id"], f["origen"], session["usuario"]["usuario"]))
    return redirect(url_for("lotes"))


@app.get("/entrar")
def entrar():
    return oauth.keycloak.authorize_redirect(url_for("autorizado", _external=True))


@app.get("/autorizado")
def autorizado():
    token = oauth.keycloak.authorize_access_token()
    info = token["userinfo"]
    session["usuario"] = {"usuario": info.get("preferred_username"), "nombre": info.get("name") or info.get("preferred_username"),
                          "sede": info.get("sede")}
    session["id_token"] = token.get("id_token")
    return redirect(url_for("lotes"))


@app.get("/salir")
def salir():
    id_token = session.pop("id_token", None)
    session.clear()
    meta = oauth.keycloak.load_server_metadata()
    destino = url_for("inicio", _external=True)
    return redirect(f"{meta['end_session_endpoint']}?post_logout_redirect_uri={destino}&id_token_hint={id_token or ''}")


@app.get("/salud")
def salud():
    try:
        with pool.connection() as c:
            n = c.execute("SELECT count(*) AS n FROM lotes").fetchone()["n"]
        return jsonify(estado="ok", base_de_datos="ok", lotes=n)
    except Exception as e:  # noqa: BLE001 - se reporta el error al monitoreo
        return jsonify(estado="error", detalle=str(e)), 503


inicializar_bd()
