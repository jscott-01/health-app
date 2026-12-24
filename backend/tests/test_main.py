"""App-level setup."""


def test_other_websites_are_not_given_access(client):
    """There are no accounts, so a page open in the owner's browser must not
    be able to use the API: no CORS headers, and preflights are refused."""
    origin = {"Origin": "https://evil.example"}
    response = client.get("/health", headers=origin)
    assert response.status_code == 200
    assert "access-control-allow-origin" not in response.headers

    preflight = client.options(
        "/health/1", headers={**origin, "Access-Control-Request-Method": "DELETE"}
    )
    assert preflight.status_code == 405
    assert "access-control-allow-origin" not in preflight.headers
