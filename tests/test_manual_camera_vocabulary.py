"""Regression tests for the trained vocabulary and manual SKU mapping."""
import json
from pathlib import Path

import pytest

from edge.billing import billing
from edge.cart_session import CartSession
from edge.database import database
from edge.database.database import initialize_database
from edge.database.product_repository import add_product, get_active_products
from edge.detection.product_resolver import Detection, ProductResolver
from edge.manual_demo import MODEL_CLASS_BY_SKU_CLASS, SKU_CATALOG, submit_manual_event
from edge.runtime.cart_runtime import StartupError, validated_catalog
from demo import manual_camera_weight_demo


MODEL_NAMES = (
    "1 to 3 Noodles", "Bru", "Coca Cola", "Lays", "Lifebuoy",
)


@pytest.fixture
def active_catalog(tmp_path, monkeypatch):
    monkeypatch.delenv("SMARTCART_DATABASE_PATH", raising=False)
    monkeypatch.setattr(database, "DATABASE_PATH", tmp_path / "demo.sqlite3")
    initialize_database()
    definition = json.loads(Path("configs/prototype_catalog.json").read_text())
    for product in definition["products"]:
        add_product(product["name"], product["barcode"], product["price"],
                    product["expected_weight"], product["yolo_class"])
    return get_active_products(), definition


def demo_validation_args():
    classes = tuple(dict.fromkeys(spec.yolo_class for spec in SKU_CATALOG.values()))
    aliases = {
        SKU_CATALOG[sku].yolo_class: model_class
        for sku, model_class in MODEL_CLASS_BY_SKU_CLASS.items()
    }
    weights = {spec.yolo_class: spec.grams for spec in SKU_CATALOG.values()}
    return classes, aliases, weights


def test_checkpoint_vocabulary_validates_explicit_manual_subset(active_catalog):
    classes, aliases, weights = demo_validation_args()
    catalog = validated_catalog(MODEL_NAMES, demo_classes=classes,
                                demo_class_aliases=aliases,
                                demo_expected_weights=weights)
    assert {product.yolo_class for product in catalog} == set(classes)
    assert len(catalog) == 5  # Bru remains outside the manual menu.
    noodles = [p for p in catalog if p.yolo_class.startswith("1 to 3 Noodles Rs")]
    assert {p.yolo_class for p in noodles} == {
        "1 to 3 Noodles Rs 5", "1 to 3 Noodles Rs 10",
    }
    assert {p.expected_weight for p in noodles} == {30, 57}
    assert all(aliases[p.yolo_class] == "1 to 3 Noodles" for p in noodles)


def test_manual_sku_prices_weights_and_billing_remain_distinct(active_catalog):
    rows, definition = active_catalog
    by_class = {item["yolo_class"]: item for item in definition["products"]}
    expected = {
        "LIFEBUOY": ("Lifebuoy", 10, 40),
        "MAGGI_5": ("1 to 3 Noodles Rs 5", 5, 30),
        "MAGGI_10": ("1 to 3 Noodles Rs 10", 10, 57),
        "COCA_COLA": ("Coca Cola", 10, 256),
        "LAYS_25G": ("Lays", 10, 25),
    }
    classes, aliases, weights = demo_validation_args()
    resolver_catalog = validated_catalog(MODEL_NAMES, demo_classes=classes,
                                         demo_class_aliases=aliases,
                                         demo_expected_weights=weights)
    session = CartSession(ProductResolver(resolver_catalog))

    for sku, (label, price, grams) in expected.items():
        spec = SKU_CATALOG[sku]
        assert spec.yolo_class == label and spec.grams == grams
        assert by_class[label]["price"] == price
        model_label = MODEL_CLASS_BY_SKU_CLASS[sku]
        event, result = submit_manual_event(
            session=session, sku=sku, signed_grams=grams,
            detections=[Detection(model_label, .95)], products=rows,
            event_id=f"{sku}-add",
        )
        assert result.success, result.reason
        assert event["product_id"] == next(row[0] for row in rows if row[5] == label)
        assert event["yolo_class"] == label

    bill = billing.get_bill(session.session_id)
    assert {row[0]: (row[3], row[4]) for row in bill} == {
        next(row[0] for row in rows if row[5] == label): (price, price)
        for label, price, _grams in expected.values()
    }
    for sku, (_label, _price, grams) in expected.items():
        result = submit_manual_event(
            session=session, sku=sku, signed_grams=-grams,
            detections=[Detection(MODEL_CLASS_BY_SKU_CLASS[sku], .95)],
            products=rows, event_id=f"{sku}-remove",
        )[1]
        assert result.success, result.reason
    assert billing.get_bill(session.session_id) == []


def test_manual_class_validation_rejects_missing_or_unknown_model_class(active_catalog):
    classes, aliases, weights = demo_validation_args()
    with pytest.raises(StartupError, match="aliases"):
        validated_catalog(MODEL_NAMES[:-1], demo_classes=classes,
                          demo_class_aliases=aliases,
                          demo_expected_weights=weights)
    invalid_aliases = dict(aliases, **{"Lays": "Unknown class"})
    with pytest.raises(StartupError, match="aliases"):
        validated_catalog(MODEL_NAMES, demo_classes=classes,
                          demo_class_aliases=invalid_aliases,
                          demo_expected_weights=weights)


def test_runner_passes_vocabulary_validation_before_camera_open(active_catalog, monkeypatch):
    billing.create_session(cart_id="CART-001")
    monkeypatch.setattr(manual_camera_weight_demo, "initialize", lambda: None)
    monkeypatch.setattr(manual_camera_weight_demo, "get_reference", lambda _path: None)
    monkeypatch.setattr(manual_camera_weight_demo, "YOLODetector",
                        lambda **_kwargs: type("Detector", (), {"class_names": MODEL_NAMES})())

    class CameraBoundaryReached(Exception):
        pass

    def stop_at_camera(_index):
        raise CameraBoundaryReached

    monkeypatch.setattr(manual_camera_weight_demo, "open_camera", stop_at_camera)
    with pytest.raises(CameraBoundaryReached):
        manual_camera_weight_demo.main(["--cart-id", "CART-001"])
