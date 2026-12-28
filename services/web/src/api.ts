// Thin wrapper around the CloudCart APIs. All calls go to the same origin; Traefik routes them.

export type Product = {
  id: number;
  sku: string;
  name: string;
  description: string;
  category: string;
  price_minor: number;
  currency: string;
  emoji: string;
};

export type OrderItem = {
  product_id: number;
  product_name: string;
  unit_price_minor: number;
  quantity: number;
  line_total_minor: number;
};

export type Order = {
  id: string;
  customer_email: string;
  customer_name: string;
  status: "PENDING" | "CONFIRMED" | "FAILED";
  total_minor: number;
  currency: string;
  created_at: string;
  confirmed_at: string | null;
  items: OrderItem[];
};

export type Info = { cloud: string; region: string; version: string; read_only: boolean };

export class ApiError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  const response = await fetch(path, {
    ...init,
    headers: { "Content-Type": "application/json", ...init?.headers },
  });
  if (!response.ok) {
    let message = `Request failed (${response.status})`;
    try {
      const body = await response.json();
      if (typeof body.detail === "string") message = body.detail;
    } catch {
      /* not JSON */
    }
    throw new ApiError(response.status, message);
  }
  return response.json() as Promise<T>;
}

export const api = {
  // Give up after 5 seconds, so a cloud that hangs counts as "no answer".
  info: () => request<Info>("/api/info", { signal: AbortSignal.timeout(5000) }),
  products: (q: string, category: string) => {
    const params = new URLSearchParams();
    if (q) params.set("q", q);
    if (category) params.set("category", category);
    return request<Product[]>(`/api/products?${params}`);
  },
  categories: () => request<string[]>("/api/products/categories"),
  order: (id: string) => request<Order>(`/api/orders/${id}`),
  orders: (email: string) => request<Order[]>(`/api/orders?email=${encodeURIComponent(email)}`),
  placeOrder: (
    body: { customer_email: string; customer_name: string; items: { product_id: number; quantity: number }[] },
    idempotencyKey: string,
  ) =>
    request<Order>("/api/orders", {
      method: "POST",
      body: JSON.stringify(body),
      headers: { "Idempotency-Key": idempotencyKey },
    }),
};

export function formatMoney(minor: number, currency: string): string {
  return new Intl.NumberFormat("en-IN", { style: "currency", currency }).format(minor / 100);
}

// A random ID for each checkout attempt (the Idempotency-Key). crypto.randomUUID() only exists on
// secure pages (https or localhost), so on a plain http address we build the same kind of ID
// from crypto.getRandomValues(), which works everywhere.
export function newKey(): string {
  if (typeof crypto.randomUUID === "function") return crypto.randomUUID();
  const b = crypto.getRandomValues(new Uint8Array(16));
  b[6] = (b[6] & 0x0f) | 0x40; // version 4
  b[8] = (b[8] & 0x3f) | 0x80; // variant
  const h = Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}
