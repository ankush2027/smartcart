"""Camera guided manual weight demo using the normal CartSession billing path.

Manual entries are operator supplied grams. This tool does not read or emulate
HX711 telemetry.
"""
from __future__ import annotations

import argparse
import logging
import uuid
import time

from edge.database.database import initialize_database
from edge.database.product_repository import get_active_products
from edge.detection.camera import open_camera
from edge.manual_demo import (DetectionEpisodeGuard, ManualInputRejected,
                               MODEL_CLASS_BY_SKU_CLASS, SKU_CATALOG,
                               submit_manual_event)
from edge.firebase.client import get_reference, initialize
from edge.model.yolo_detector import DEFAULT_MODEL_PATH, YOLODetector
from edge.pairing.session_store import get_active_session_for_cart
from edge.runtime.cart_runtime import resume_session, validated_catalog, StartupError


def _product_rows():
    return list(get_active_products())


class SessionBinding:
    """Follow the paired cart; never carry a prompted event between sessions."""
    def __init__(self, cart_id, attach):
        self.cart_id = cart_id
        self.attach = attach
        self.session = None
        self.reason = ""

    def refresh(self):
        previous = self.session
        meta = get_active_session_for_cart(self.cart_id)
        if meta is None:
            self.session = None
            self.reason = ""
        elif previous is None or previous.session_id != meta['session_id']:
            self.session = None
            try:
                self.session = self.attach()
                self.reason = ""
            except StartupError as error:
                self.reason = str(error)
        return self.session is not previous

    def is_current(self, prompted_session):
        meta = get_active_session_for_cart(self.cart_id)
        return meta is not None and meta['session_id'] == prompted_session.session_id


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cart-id", required=True)
    parser.add_argument("--model", default=str(DEFAULT_MODEL_PATH))
    parser.add_argument("--camera-index", type=int, default=0)
    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO)
    initialize_database()
    initialize()
    firebase_ref = get_reference("/")
    detector = YOLODetector(model_path=args.model)
    # The checkpoint uses one generic noodles class, while billing has two
    # operator-selected noodle SKUs. Validate each selected catalogue class
    # against its explicit model class; keep billing labels distinct.
    demo_classes = tuple(dict.fromkeys(spec.yolo_class for spec in SKU_CATALOG.values()))
    demo_class_aliases = {
        SKU_CATALOG[sku].yolo_class: model_class
        for sku, model_class in MODEL_CLASS_BY_SKU_CLASS.items()
    }
    demo_expected_weights = {
        spec.yolo_class: spec.grams for spec in SKU_CATALOG.values()
    }
    validated_catalog(detector.class_names, demo_classes=demo_classes,
                      demo_class_aliases=demo_class_aliases,
                      demo_expected_weights=demo_expected_weights)
    def attach():
        return resume_session(args.cart_id, detector, firebase_ref,
                              demo_classes=demo_classes,
                              demo_class_aliases=demo_class_aliases,
                              demo_expected_weights=demo_expected_weights)
    binding = SessionBinding(args.cart_id, attach)
    logging.getLogger("ultralytics").setLevel(logging.WARNING)
    products = _product_rows()
    menu = []
    for sku, spec in SKU_CATALOG.items():
        row = next((row for row in products if row[5] == spec.yolo_class), None)
        if row is not None:
            menu.append((sku, spec.yolo_class, spec.grams, row[0], row[1]))
    if len(menu) != len(SKU_CATALOG):
        available = {row[5] for row in products}
        missing = sorted({spec.yolo_class for spec in SKU_CATALOG.values()} - available)
        parser.error("Active catalogue is missing required camera classes: " + ", ".join(missing))

    camera = open_camera(args.camera_index)
    import cv2
    print("================================")
    print("SMARTCART MANUAL DEMO")
    print("================================")
    print("Manual operator weights are used; no load-cell telemetry is read.")
    print("Press q in the camera window, or Ctrl-C here, to quit safely.")
    for number, (sku, _label, grams, _product_id, name) in enumerate(menu, 1):
        print(f"{number}. {name} [{sku}] — {grams}g")
    detection_guard = DetectionEpisodeGuard()
    last_status = None
    try:
        while True:
            changed = binding.refresh()
            if changed:
                detection_guard = DetectionEpisodeGuard()
            session = binding.session
            status = (f"Ready for {args.cart_id}, session {session.session_id}."
                      if session else f"Waiting for {args.cart_id}: pair it in the app after payment. {binding.reason}")
            if status != last_status:
                print(status)
                last_status = status
            ok, frame = camera.read()
            if not ok:
                print("Rejected: camera frame unavailable")
                continue
            cv2.imshow("SmartCart manual weight demo", frame)
            if cv2.waitKey(1) & 0xFF == ord("q"):
                break
            if session is None:
                time.sleep(0.1)
                continue
            found = detector.detect(frame)
            available = detection_guard.available(found)
            if not available:
                continue
            for detection in available:
                print(f"Detected: {detection.yolo_class} confidence={detection.confidence:.1%}")
            try:
                sku = input("Select SKU (number or SKU; Enter skips): ").strip().upper()
                if not sku:
                    continue
                if sku.isdigit() and 1 <= int(sku) <= len(menu):
                    sku = menu[int(sku) - 1][0]
                choices = [item for item in menu if item[0] == sku]
                if not choices:
                    print(f"Choose 1–5 only (you entered {sku!r}); Enter skips.")
                    continue
                _, label, demo_grams, product_id, name = choices[0]
                print(f"Selected {sku}: {name}; model class {label}")
                action = input("ADD [A], REMOVE [R], or signed grams directly (Enter cancels): ").strip().upper()
                if not action:
                    print("Cancelled.")
                    continue
                if action in ("A", "ADD", "R", "REMOVE"):
                    sign = 1 if action in ("A", "ADD") else -1
                    raw = input(f"Enter signed weight ({'+' if sign > 0 else '-'}{demo_grams}; Enter cancels): ").strip()
                    if not raw:
                        print("Cancelled.")
                        continue
                    delta = float(raw)
                    if delta * sign <= 0:
                        raise ManualInputRejected("Weight sign does not match the selected action")
                elif action.startswith(("+", "-")):
                    delta = float(action)
                else:
                    raise ManualInputRejected(f"Choose A/R or enter +{demo_grams}/-{demo_grams}")
                # A payment or re-pair may happen while input() is waiting.
                # Never move a previously prompted action into a new customer's bill.
                if not binding.is_current(session):
                    print("Session changed while entering weight. Entry cancelled; present the product again after pairing.")
                    continue
                event_id = str(uuid.uuid4())
                event, result = submit_manual_event(
                    session=session, sku=sku, signed_grams=delta, detections=available,
                    products=products, event_id=event_id)
                if result.success:
                    detection_guard.consume(event["detected_label"])
                    print("Move the product out of view before the next event.")
                    verb = "added" if delta > 0 else "removed"
                    print(f"SUCCESS: {name} {verb}.")
                    print(f"Customer cart updated. event_id={event['event_id']}; source={event['source']}")
                else:
                    print(f"Rejected: {result.reason}; source=manual_demo event_id={event_id}")
            except (ManualInputRejected, ValueError) as error:
                print(f"Rejected: invalid manual weight input ({error}); source=manual_demo")
            except EOFError:
                print("Input closed; shutting down safely.")
                break
            except KeyboardInterrupt:
                print("\nOperator requested exit.")
                break
    except KeyboardInterrupt:
        print("\nOperator requested exit.")
    finally:
        camera.release()
        cv2.destroyAllWindows()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
