def test_health_repond_ok(client):
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_health_ne_revele_rien(client):
    """Ni version, ni environnement, ni état des dépendances."""
    assert set(client.get("/health").json()) == {"status"}
