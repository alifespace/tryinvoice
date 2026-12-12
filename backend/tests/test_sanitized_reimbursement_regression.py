import json
import re
from decimal import Decimal
from functools import partial
from io import BytesIO
from zipfile import ZipFile

from openpyxl import load_workbook
from openpyxl.worksheet.worksheet import Worksheet

from tests.test_e2e_flow import _items, _pdf, _upload

pytest_plugins = ("tests.test_e2e_flow",)

_CARD = "4242424242424242"
_CENT = Decimal("0.01")
_EXPECTED_AMOUNTS = {
    "Harbor Grill": (Decimal("100.00"), Decimal("33.33")),
    "云海餐厅": (Decimal("128.50"), Decimal("128.50")),
    "Central Cafe": (Decimal("60.00"), Decimal("60.00")),
    "Uber": (Decimal("45.00"), Decimal("40.00")),
    "Skyline Transfer": (Decimal("52.50"), Decimal("52.50")),
}
_EXPECTED_TOTALS = {
    "USD": (Decimal("197.50"), Decimal("125.83")),
    "CNY": (Decimal("128.50"), Decimal("128.50")),
    "HKD": (Decimal("60.00"), Decimal("60.00")),
}
_SCENARIOS = (
    (
        "harbor-invoice.jpg",
        ("Invoice", "Harbor Grill", "2026-10-02", "$100.00"),
        {"guests": "3"},
    ),
    (
        "harbor-receipt.jpg",
        ("Receipt", "Harbor Grill", "2026-10-02", "$100.00"),
        {"guests": "3"},
    ),
    (
        "harbor-receipt-reshot.jpg",
        ("Receipt", "Harbor Grill", "2026-10-02", "$100.00"),
        {"guests": "3"},
    ),
    ("yunhai-invoice.jpg", ("Invoice", "云海餐厅", "2026-10-02", "¥128.50"), {}),
    ("yunhai-receipt.jpg", ("Receipt", "云海餐厅", "2026-10-02", "¥128.50"), {}),
    (
        "central-cafe-invoice.jpg",
        ("Invoice", "Central Cafe", "2026-10-02", "HK$60.00"),
        {},
    ),
    ("uber-invoice.jpg", ("Invoice", "Uber", "2026-10-02", "$45.00"), {"tip": "$5.00"}),
    ("uber-receipt.jpg", ("Receipt", "Uber", "2026-10-02", "$45.00"), {"tip": "$5.00"}),
    (
        "lax-invoice.jpg",
        ("Invoice", "Skyline Transfer", "2026-10-01", "$52.50"),
        {"airport": "LAX"},
    ),
    (
        "lax-receipt.jpg",
        ("Receipt", "Skyline Transfer", "2026-10-01", "$52.50"),
        {"airport": "LAX"},
    ),
)
_EXPECTED_VOUCHERS = frozenset(
    {
        "EAT_20261002_USD_100-00_invoice.jpg",
        "EAT_20261002_USD_100-00_receipt.jpg",
        "EAT_20261002_CNY_128-50_invoice.jpg",
        "EAT_20261002_CNY_128-50_receipt.jpg",
        "DRINK_20261002_HKD_60-00_invoice.jpg",
        "Others_20261002_USD_45-00_invoice.jpg",
        "Others_20261002_USD_45-00_receipt.jpg",
        "TRANS_FromLAX_20261001_USD_52-50_invoice.jpg",
        "TRANS_FromLAX_20261001_USD_52-50_receipt.jpg",
    }
)


def _money(value: object) -> Decimal:
    return Decimal(str(value)).quantize(_CENT)


def _lines(
    role: str,
    merchant: str,
    day: str,
    total: str,
    *,
    tip: str | None = None,
    guests: str | None = None,
    airport: str | None = None,
) -> tuple[str, ...]:
    lines = [role, f"Merchant: {merchant}", f"Date: {day}", f"Total: {total}"]
    if tip is not None:
        lines.append(f"Tip: {tip}")
    if guests is not None:
        lines.append(f"Guests: {guests}")
    if airport is not None:
        lines.append(f"Airport: {airport}")
    lines.append(f"Card: {_CARD}")
    return tuple(lines)


def _assert_tx(
    tx: dict[str, object],
    category: str,
    currency: str,
    scope: str,
    detail: str,
    claim: Decimal,
    status: str,
) -> None:
    assert (
        tx["category"],
        tx["currency"],
        tx["region_scope"],
        tx["region_detail"],
    ) == (category, currency, scope, detail)
    assert _money(tx["claim_amount"]) == claim
    assert tx["payment_status"] == status


def _assert_transactions(items: list[dict[str, object]]) -> None:
    by_merchant = {tx["merchant"]: tx for tx in items}
    assert set(by_merchant) == set(_EXPECTED_AMOUNTS)
    harbor = by_merchant["Harbor Grill"]
    _assert_tx(harbor, "EAT", "USD", "in_scope", "美洲", Decimal("33.33"), "paired")
    assert harbor["split_count"] == 3 and "MEAL_SPLIT" in harbor["flags"]
    _assert_tx(
        by_merchant["云海餐厅"],
        "EAT",
        "CNY",
        "out_of_scope",
        "大陆",
        Decimal("128.50"),
        "paired",
    )
    drink = by_merchant["Central Cafe"]
    _assert_tx(
        drink, "DRINK", "HKD", "out_of_scope", "HK", Decimal("60.00"), "missing_payment"
    )
    assert "MISSING_PAYMENT" in drink["flags"]
    ride = by_merchant["Uber"]
    _assert_tx(ride, "Others", "USD", "in_scope", "美洲", Decimal("40.00"), "paired")
    assert "TIP_EXCLUDED" in ride["flags"] and _money(ride["tip_amount"]) == Decimal(
        "5.00"
    )
    transfer = by_merchant["Skyline Transfer"]
    _assert_tx(transfer, "TRANS", "USD", "in_scope", "美洲", Decimal("52.50"), "paired")
    assert (transfer["airport_direction"], transfer["airport_iata"]) == ("From", "LAX")


def _evaluate(sheet: Worksheet, coordinate: str) -> Decimal:
    value = sheet[coordinate].value
    if not isinstance(value, str) or not value.startswith("="):
        return _money(value or 0)
    total = re.fullmatch(r"SUM\(([IJ])(\d+):\1(\d+)\)", value[1:])
    if total is None:
        refs = re.findall(r"[IJ]\d+", value[1:])
        return sum((_evaluate(sheet, ref) for ref in refs), Decimal("0.00"))
    column, first, last = total.groups()
    rows = range(int(first), int(last) + 1)
    return sum((_evaluate(sheet, f"{column}{row}") for row in rows), Decimal("0.00"))


def _assert_workbook(content: bytes) -> None:
    workbook = load_workbook(BytesIO(content), data_only=False)
    sheet = workbook["明细"]
    rows = list(sheet.iter_rows(values_only=True))
    values = [value for row in rows for value in row]
    assert _CARD not in str(values)
    details = {row[6]: row for row in rows[1:] if row[6] in _EXPECTED_AMOUNTS}
    assert set(details) == set(_EXPECTED_AMOUNTS)
    for merchant, (original, claim) in _EXPECTED_AMOUNTS.items():
        assert _money(details[merchant][8]) == original
        assert _money(details[merchant][9]) == claim
    totals = {row[7]: index for index, row in enumerate(rows, 1) if row[6] == "合计"}
    assert set(totals) == set(_EXPECTED_TOTALS)
    for currency, (original, claim) in _EXPECTED_TOTALS.items():
        assert _evaluate(sheet, f"I{totals[currency]}") == original
        assert _evaluate(sheet, f"J{totals[currency]}") == claim
    formulas = [v for v in values if isinstance(v, str) and v.startswith("=SUM(")]
    assert len(formulas) >= 3
    workbook.close()


def _assert_archive(exported: object, storage: object) -> None:
    assert exported.status_code == 200 and _CARD not in exported.text
    result = exported.json()
    assert (result["transactions"], result["vouchers"]) == (5, 9)
    _, archive_bytes, content_type = storage.puts[-1]
    assert content_type == "application/zip"
    with ZipFile(BytesIO(archive_bytes)) as archive:
        members = archive.namelist()
        assert _CARD not in "".join(members)
        workbooks = [name for name in members if name.endswith(".xlsx")]
        vouchers = [
            name for name in members if name.endswith(("_invoice.jpg", "_receipt.jpg"))
        ]
        assert len(workbooks) == 1 and set(vouchers) == _EXPECTED_VOUCHERS
        assert re.fullmatch(r"出差报销汇总_\d{4}-\d{2}-\d{2}\.xlsx", workbooks[0])
        assert len(members) == 11
        manifest = json.loads(archive.read(".processed_manifest.json").decode())
        entries = manifest["entries"]
        assert len(entries) == 9
        assert {entry["export_filename"] for entry in entries} == _EXPECTED_VOUCHERS
        assert _CARD not in json.dumps(manifest, ensure_ascii=False)
        originals = {entry["original_filename"] for entry in entries}
        assert len(originals) == 9
        receipts = {"harbor-receipt.jpg", "harbor-receipt-reshot.jpg"}
        assert len(receipts & originals) == 1
        _assert_workbook(archive.read(workbooks[0]))


def test_sanitized_reimbursement_full_chain(flow_api: tuple) -> None:
    client, conn, user, batch, storage, headers = flow_api
    upload = partial(_upload, client, storage, user, batch, headers)
    for filename, fields, options in _SCENARIOS:
        upload(filename, f"synthetic {filename}".encode(), *_lines(*fields, **options))
    upload(
        "trip-application.pdf",
        _pdf(
            "Business Trip Application\nStart: 2026-10-01\nEnd: 2026-10-03\n"
            "Destination Airport: LAX"
        ),
        mime_type="application/pdf",
    )
    processed = client.post(f"/api/v1/batches/{batch}/process", headers=headers)
    assert processed.status_code == 200 and _CARD not in processed.text
    summary = processed.json()
    assert (summary["processed_documents"], summary["transactions"]) == (11, 5)
    assert summary["missing_alerts"] == 1
    duplicates = conn.execute(
        "SELECT count(*) FROM public.raw_documents "
        "WHERE batch_id=%s AND duplicate_of_id IS NOT NULL",
        (batch,),
    ).fetchone()[0]
    assert duplicates == 1
    extracted = conn.execute(
        "SELECT extracted_json::text FROM public.raw_documents WHERE batch_id=%s",
        (batch,),
    ).fetchall()
    assert _CARD not in str(extracted)
    listing = client.get(f"/api/v1/batches/{batch}/transactions", headers=headers)
    assert listing.status_code == 200 and _CARD not in listing.text
    payload = listing.json()
    _assert_transactions(_items(payload))
    alerts = payload["missing_alerts"]
    assert len(alerts) == 1
    alert = alerts[0]
    assert (alert["code"], alert["direction"], alert["iata"]) == (
        "MISSING_AIRPORT_TRANSFER",
        "To",
        "LAX",
    )
    assert alert["expected_date"] == "2026-10-03"
    exported = client.post(f"/api/v1/batches/{batch}/export", headers=headers)
    _assert_archive(exported, storage)
