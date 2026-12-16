#!/usr/bin/env python3
"""Manual, opt-in smoke test of live Conta Miau email delivery.

Run from a checkout of this branch. No admin keys, dependencies, logs, or
persisted credentials. Use a new email address controlled by the operator.
"""
import getpass
import json
import re
import sys
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


def config():
    source = (Path(__file__).resolve().parents[1] / "lib/cloud_backup.dart").read_text()
    def literal(name):
        match = re.search(r"const\s+" + name + r"\s*=\s*'([^']+)';", source)
        if not match:
            raise RuntimeError("Configuração pública do aplicativo não encontrada.")
        return match.group(1)
    url, key = literal("cloudUrl"), literal("cloudKey")
    if not re.fullmatch(r"https://[a-z0-9]+\.supabase\.co", url):
        raise RuntimeError("URL inesperada; não enviando credenciais.")
    if not key.startswith("sb_publishable_"):
        try:
            import base64
            payload = key.split(".")[1]
            claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
            if claims.get("role") != "anon":
                raise ValueError()
        except (ValueError, IndexError, KeyError):
            raise RuntimeError("Use apenas a chave pública anon/publishable.") from None
    return url, key


def request(url, key, path, body, method="POST", token=None):
    headers = {"apikey": key, "Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    req = Request(url + "/auth/v1/" + path, data=json.dumps(body).encode(),
                  headers=headers, method=method)
    try:
        with urlopen(req, timeout=25) as response:
            raw = response.read()
            return response.status, json.loads(raw) if raw else {}
    except HTTPError as error:
        # Do not display server bodies: may contain personal data.
        return error.code, {}
    except (URLError, TimeoutError):
        raise RuntimeError("Falha de conexão. Não repita envios automaticamente.") from None


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def password(label):
    value = getpass.getpass(label)
    require(len(value) >= 12, "Use uma senha de teste exclusiva com pelo menos 12 caracteres.")
    require(getpass.getpass("Repita: ") == value, "As senhas não coincidem.")
    return value


def main():
    url, key = config()
    print("Teste REAL: cria uma conta no projeto miau-apps e envia dois e-mails.")
    print("Use um endereço novo de teste sob seu controle. Não use sua conta principal.")
    require(input("Digite TESTAR para autorizar: ").strip() == "TESTAR", "Cancelado.")
    email = input("E-mail de teste: ").strip()
    require(re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", email), "E-mail inválido.")
    first = password("Senha inicial de teste: ")
    second = password("Nova senha de teste: ")
    require(first != second, "As duas senhas devem ser diferentes.")

    status, signup = request(url, key, "signup", {"email": email, "password": first})
    require(200 <= status < 300, f"Cadastro não aceito (HTTP {status}). Confira Auth Logs.")
    require(not signup.get("access_token"), "Cadastro retornou sessão sem confirmação; revise as configurações.")
    print("Cadastro aceito, sem sessão. Confira a caixa de entrada e spam.")
    status, _ = request(url, key, "token?grant_type=password", {"email": email, "password": first})
    require(status in (400, 401, 403, 422), f"Login pré-confirmação inesperado (HTTP {status}).")
    require(input("Após receber e abrir o link de confirmação, digite CONFIRMADO: ").strip() == "CONFIRMADO",
            "Entrega não confirmada; teste interrompido.")
    status, session = request(url, key, "token?grant_type=password", {"email": email, "password": first})
    require(status == 200 and session.get("access_token") and session.get("user", {}).get("email_confirmed_at"),
            f"Login confirmado não validado (HTTP {status}).")
    user_id = session["user"]["id"]
    print("OK: login após confirmação.")

    status, _ = request(url, key, "recover", {"email": email})
    require(200 <= status < 300, f"Recuperação não aceita (HTTP {status}). Confira SMTP e limites.")
    print("Confira o e-mail de recuperação e o remetente. Não abra link de reset; use o código.")
    code = getpass.getpass("Código recebido (não será exibido): ").strip()
    require(re.fullmatch(r"\d{6,10}", code), "Código inválido.")
    status, recovery = request(url, key, "verify", {"email": email, "token": code, "type": "recovery"})
    require(status == 200 and recovery.get("access_token") and recovery.get("user", {}).get("id") == user_id,
            f"Código não verificado (HTTP {status}).")
    status, _ = request(url, key, "user", {"password": second}, method="PUT", token=recovery["access_token"])
    require(200 <= status < 300, f"Redefinição não aceita (HTTP {status}).")
    status, _ = request(url, key, "token?grant_type=password", {"email": email, "password": first})
    require(status in (400, 401, 403, 422), f"Senha anterior ainda aceita ou resposta inesperada (HTTP {status}).")
    status, new_session = request(url, key, "token?grant_type=password", {"email": email, "password": second})
    require(status == 200 and new_session.get("access_token") and new_session.get("user", {}).get("id") == user_id,
            f"Login com nova senha não validado (HTTP {status}).")
    status, _ = request(url, key, "verify", {"email": email, "token": code, "type": "recovery"})
    require(status in (400, 401, 403, 422), f"Reutilização do código inesperada (HTTP {status}).")
    print("OK: confirmação, recuperação, nova senha e código de uso único.")
    print("A conta de teste foi mantida para a validação social. Remova-a no painel quando terminar.")
    print("Registre apenas o resultado; não copie e-mail, senhas, tokens ou código para o GitHub.")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, KeyboardInterrupt, EOFError) as error:
        print(f"Teste não concluído: {error}", file=sys.stderr)
        sys.exit(1)
