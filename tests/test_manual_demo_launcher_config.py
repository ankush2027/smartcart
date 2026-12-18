from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def test_manual_demo_launcher_defaults_to_existing_cloud_api_port():
    script = (ROOT / 'scripts' / 'start-manual-demo.sh').read_text()

    assert 'SMARTCART_API_PORT="${SMARTCART_API_PORT:-5051}"' in script
    assert 'if [[ -n "$LISTENERS" ]]' in script
    assert 'if [[ "$CORRECT" == 1 ]] && local_probe' in script
    assert "*'-m edge.cloud.run'*" in script
    assert 'SMARTCART_DATABASE_PATH=$EXPECTED_DB' in script
    assert 'SMARTCART_FIREBASE_URL=$SMARTCART_FIREBASE_URL' in script
