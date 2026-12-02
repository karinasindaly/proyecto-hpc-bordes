#!/usr/bin/env python3
"""
costo.py — Costo aproximado del clúster en Azure (Ruta B).

Toma los precios públicos de pago por uso de la API de precios de Azure (no requiere iniciar sesión)
y los multiplica por las horas que estuvo encendido el clúster:

    costo = horas x ( precio_hora(líder) + n_workers x precio_hora(worker)
                      + n_vms x precio_hora(IP pública Standard)
                      + n_vms x precio_mes(disco) / 730 )

Las horas salen de la etiqueta "creado" del grupo de recursos (la pone 01-crear-infra.sh) hasta ahora,
o se pasan a mano con --horas. Es una cota superior: si apagaste (desasignaste) las VMs un rato, ese
tiempo no se cobra el cómputo. El costo real lo ves en el portal: Cost Management + Billing.

Uso: python3 costo.py --region centralus --lider Standard_B2s --worker Standard_B1ms --workers 2 \
                      --creado 2026-12-03T15:00:00Z [--horas 6.5] [--disco-gb 30] [--salida costo.md]
"""
import argparse
import json
import urllib.parse
import urllib.request
from datetime import datetime, timezone

API = "https://prices.azure.com/api/retail/prices"
HORAS_MES = 730


def consultar(filtro):
    url = f"{API}?{urllib.parse.urlencode({'$filter': filtro})}"
    items = []
    while url:
        with urllib.request.urlopen(url, timeout=30) as r:
            datos = json.load(r)
        items.extend(datos.get("Items", []))
        url = datos.get("NextPageLink")
    return items


def precio_vm(region, sku):
    """Precio por hora de la VM Linux, pago por uso (sin Spot ni Low Priority)."""
    items = consultar(f"serviceName eq 'Virtual Machines' and armRegionName eq '{region}' "
                      f"and armSkuName eq '{sku}' and priceType eq 'Consumption'")
    for it in items:
        nombre = it["productName"] + " " + it["skuName"]
        if "Windows" in nombre or "Spot" in nombre or "Low Priority" in nombre:
            continue
        return it["retailPrice"], it["unitOfMeasure"]
    return None, None


def precio_ip(region):
    items = consultar(f"serviceName eq 'Virtual Network' and armRegionName eq '{region}' "
                      f"and priceType eq 'Consumption'")
    for it in items:
        if "Standard IPv4 Static Public IP" in it["meterName"]:
            return it["retailPrice"], it["unitOfMeasure"]
    return None, None


def precio_disco(region, gb):
    """Disco administrado StandardSSD: el tamaño se redondea al nivel E (E4 = 32 GiB, E6 = 64 GiB...)."""
    niveles = [(4, 32), (6, 64), (10, 128), (15, 256)]
    nivel = next((n for n, cap in niveles if gb <= cap), 15)
    items = consultar(f"serviceName eq 'Storage' and armRegionName eq '{region}' "
                      f"and meterName eq 'E{nivel} LRS Disk' and priceType eq 'Consumption'")
    for it in items:
        if "Standard SSD" in it["productName"]:
            return it["retailPrice"], f"E{nivel} {it['unitOfMeasure']}"
    return None, None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--region", required=True)
    ap.add_argument("--lider", required=True)
    ap.add_argument("--worker", required=True)
    ap.add_argument("--workers", type=int, default=2)
    ap.add_argument("--disco-gb", type=int, default=30)
    ap.add_argument("--creado", help="fecha ISO de creación (etiqueta del grupo de recursos)")
    ap.add_argument("--horas", type=float, help="horas encendido (si no se da, se usa --creado)")
    ap.add_argument("--salida")
    a = ap.parse_args()

    if a.horas is None:
        if not a.creado:
            ap.error("da --horas o --creado")
        inicio = datetime.strptime(a.creado, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
        a.horas = (datetime.now(timezone.utc) - inicio).total_seconds() / 3600

    n_vms = 1 + a.workers
    p_lider, u1 = precio_vm(a.region, a.lider)
    p_worker, u2 = precio_vm(a.region, a.worker)
    p_ip, u3 = precio_ip(a.region)
    p_disco, u4 = precio_disco(a.region, a.disco_gb)

    filas = [
        (f"VM líder {a.lider}", 1, p_lider, u1, (p_lider or 0) * a.horas),
        (f"VM worker {a.worker}", a.workers, p_worker, u2, (p_worker or 0) * a.workers * a.horas),
        ("IP pública Standard", n_vms, p_ip, u3, (p_ip or 0) * n_vms * a.horas),
        (f"Disco StandardSSD {a.disco_gb} GB", n_vms, p_disco, u4,
         (p_disco or 0) * n_vms * a.horas / HORAS_MES),
    ]
    total = sum(f[4] for f in filas)

    lineas = [
        f"# Costo aproximado del clúster ({a.region})",
        "",
        f"Horas encendido: **{a.horas:.2f} h** (desde la creación del grupo de recursos hasta el cálculo).",
        "",
        "| Recurso | Cantidad | Precio unitario (USD) | Unidad | Costo (USD) |",
        "|---|---|---|---|---|",
    ]
    for nombre, n, p, u, c in filas:
        precio = f"{p:.4f}" if p is not None else "no encontrado"
        lineas.append(f"| {nombre} | {n} | {precio} | {u or '—'} | {c:.2f} |")
    lineas += [
        f"| **Total** | | | | **{total:.2f}** |",
        "",
        "Precios de lista de pago por uso (API pública de precios de Azure). Se descuentan del crédito de",
        "Azure for Students; el tráfico dentro de la red virtual no se cobra. Cifra real: portal de Azure →",
        "Cost Management + Billing → Análisis de costos, filtrando por el grupo de recursos.",
    ]
    texto = "\n".join(lineas)
    print(texto)
    if a.salida:
        with open(a.salida, "w", encoding="utf-8") as f:
            f.write(texto + "\n")


if __name__ == "__main__":
    main()
