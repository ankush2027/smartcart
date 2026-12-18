"""Regression coverage for camera sessions closed by payment/release."""
from types import SimpleNamespace
import sys

from demo import manual_camera_weight_demo as runner
from edge.billing import billing
from tests.test_manual_camera_vocabulary import active_catalog, MODEL_NAMES, demo_validation_args
from edge.runtime.cart_runtime import resume_session


def test_camera_rebinds_after_completed_session_without_reusing_old_entry(active_catalog):
    classes, aliases, weights = demo_validation_args()
    detector = SimpleNamespace(class_names=MODEL_NAMES)
    def attach():
        return resume_session('CART-001', detector, None, demo_classes=classes,
                              demo_class_aliases=aliases, demo_expected_weights=weights)
    binding = runner.SessionBinding('CART-001', attach)
    assert not binding.refresh()
    assert binding.session is None
    first = billing.create_session(cart_id='CART-001')
    assert binding.refresh()
    prompted = binding.session
    assert prompted.session_id == first
    assert binding.is_current(prompted)
    assert not binding.refresh()
    billing.complete_session(first)
    assert not binding.is_current(prompted)
    assert binding.refresh()
    assert binding.session is None
    second = billing.create_session(cart_id='CART-001')
    assert binding.refresh()
    assert binding.session.session_id == second
    assert not binding.is_current(prompted)
    assert binding.is_current(binding.session)


def test_repair_during_prompt_invalidates_old_input(active_catalog):
    sid = billing.create_session(cart_id='CART-001')
    binding = runner.SessionBinding('CART-001', lambda: SimpleNamespace(session_id=sid))
    binding.refresh()
    prompted = binding.session
    billing.complete_session(sid)
    billing.create_session(cart_id='CART-001')
    assert not binding.is_current(prompted)


def test_ctrl_c_in_camera_loop_releases_camera_without_traceback(active_catalog, monkeypatch):
    monkeypatch.setattr(runner, 'initialize', lambda: None)
    monkeypatch.setattr(runner, 'get_reference', lambda path: None)
    monkeypatch.setattr(runner, 'YOLODetector', lambda **kw: SimpleNamespace(class_names=MODEL_NAMES))
    released = []
    camera = SimpleNamespace(read=lambda: (True, object()), release=lambda: released.append('camera'))
    monkeypatch.setattr(runner, 'open_camera', lambda index: camera)
    def interrupt(delay): raise KeyboardInterrupt
    monkeypatch.setitem(sys.modules, 'cv2', SimpleNamespace(
        imshow=lambda *a: None, waitKey=interrupt,
        destroyAllWindows=lambda: released.append('windows')))
    assert runner.main(['--cart-id', 'CART-001']) == 0
    assert released == ['camera', 'windows']
