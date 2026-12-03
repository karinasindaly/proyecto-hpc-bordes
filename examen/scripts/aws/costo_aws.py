#!/usr/bin/env python3
"""
costo_aws.py — Costo aproximado del clúster en AWS (Ruta B).

    costo = horas x ( n_instancias x precio_hora(t3.medium)
                      + n_instancias x precio_hora(IPv4 pública)
                      + n_instancias x GB_disco x precio_GB_mes(gp3) / 730 )

Precios de lista bajo demanda de us-east-1 (Linux). Las horas salen de la etiqueta "creado" de la VPC
(la pone 01-crear-infra.sh) hasta ahora, o se pasan con --horas. Es una cota superior: mientras las
instancias están detenidas no se cobra el cómputo. El cargo real aparece en la consola de AWS:
Billing and Cost Management -> Bills (o en el panel de créditos del plan gratuito).

Uso: python costo_aws.py --tipo t3.medium --instancias 3 --disco-gb 30 --creado 2026-12-03T01:00:00Z
"""
import argparse
from datetime import datetime, timezone

# USD, us-east-1, bajo demanda (consultados en la página de precios de EC2/EBS/VPC)
PRECIO_HORA = {"t3.micro": 0.0104, "t3.small": 0.0208, "t3.medium": 0.0416, "t3.large": 0.0832,
               "c7i-flex.large": 0.0848, "m7i-flex.large": 0.0958}
PRECIO_IPV4_HORA = 0.005        # cada IPv4 pública
PRECIO_GP3_GB_MES = 0.08
HORAS_MES = 730


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tipo", default="c7i-flex.large")
    ap.add_argument("--instancias", type=int, default=3)
    ap.add_argument("--disco-gb", type=int, default=30)
    ap.add_argument("--creado")
    ap.add_argument("--horas", type=float)
    ap.add_argument("--salida")
    a = ap.parse_args()
    if a.horas is None:
        if not a.creado:
            ap.error("da --horas o --creado")
        inicio = datetime.strptime(a.creado, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
        a.horas = (datetime.now(timezone.utc) - inicio).total_seconds() / 3600

    n, h = a.instancias, a.horas
    filas = [
        (f"Instancia EC2 {a.tipo}", n, PRECIO_HORA[a.tipo], "hora", PRECIO_HORA[a.tipo] * n * h),
        ("IPv4 pública", n, PRECIO_IPV4_HORA, "hora", PRECIO_IPV4_HORA * n * h),
        (f"Disco EBS gp3 {a.disco_gb} GB", n, PRECIO_GP3_GB_MES, "GB-mes",
         PRECIO_GP3_GB_MES * a.disco_gb * n * h / HORAS_MES),
    ]
    total = sum(f[4] for f in filas)
    lineas = [
        "# Costo aproximado del clúster (AWS us-east-1)", "",
        f"Horas desde la creación hasta el borrado: **{h:.2f} h**.", "",
        "| Recurso | Cantidad | Precio unitario (USD) | Unidad | Costo (USD) |", "|---|---|---|---|---|",
    ]
    lineas += [f"| {r} | {c} | {p:.4f} | {u} | {t:.2f} |" for r, c, p, u, t in filas]
    lineas += [f"| **Total** | | | | **{total:.2f}** |", "",
               "Precios de lista bajo demanda de us-east-1. Se descuentan de los créditos del plan gratuito de AWS; "
               "el tráfico dentro de la misma zona por IP privada no se cobra. Cifra real: consola de AWS → "
               "Billing and Cost Management."]
    texto = "\n".join(lineas)
    print(texto)
    if a.salida:
        with open(a.salida, "w", encoding="utf-8") as f:
            f.write(texto + "\n")


if __name__ == "__main__":
    main()
