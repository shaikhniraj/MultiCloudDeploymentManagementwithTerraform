import { FormEvent, useEffect, useRef, useState } from "react";
import { api, ApiError, formatMoney, Info, newKey, Order, Product } from "./api";

type View = { name: "shop" } | { name: "cart" } | { name: "orders" } | { name: "order"; id: string };
type Cart = Record<number, { product: Product; quantity: number }>;

const MAX_QTY = 10;

// Names for the "Served by" bar. An unknown cloud is shown as it is.
const CLOUD_NAMES: Record<string, string> = { aws: "AWS", azure: "Azure", gcp: "Google Cloud", local: "your computer" };
const cloudName = (cloud: string) => CLOUD_NAMES[cloud] ?? cloud;

function load<T>(key: string, fallback: T): T {
  try {
    const raw = localStorage.getItem(key);
    return raw ? (JSON.parse(raw) as T) : fallback;
  } catch {
    return fallback;
  }
}

function save(key: string, value: unknown) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch {
    /* storage blocked: cart just won't survive a reload */
  }
}

export default function App() {
  const [view, setView] = useState<View>({ name: "shop" });
  const [cart, setCart] = useState<Cart>(() => load("cloudcart.cart", {}));
  const [info, setInfo] = useState<Info | null>(null); // last answer; kept while no cloud answers
  const [online, setOnline] = useState(false);
  const [switched, setSwitched] = useState("");
  const lastCloud = useRef("");

  useEffect(() => save("cloudcart.cart", cart), [cart]);

  // Refresh "which cloud is serving me" regularly, so a failover shows up in the bar at the top.
  useEffect(() => {
    const refresh = () =>
      api
        .info()
        .then((now) => {
          const before = lastCloud.current;
          if (before && before !== now.cloud) {
            const time = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
            setSwitched(`Switched from ${cloudName(before)} to ${cloudName(now.cloud)} at ${time}.`);
          }
          lastCloud.current = now.cloud;
          setInfo(now);
          setOnline(true);
        })
        .catch(() => setOnline(false));
    refresh();
    const timer = setInterval(refresh, 10_000);
    return () => clearInterval(timer);
  }, []);

  const count = Object.values(cart).reduce((n, line) => n + line.quantity, 0);

  const addToCart = (product: Product) =>
    setCart((c) => ({
      ...c,
      [product.id]: { product, quantity: Math.min((c[product.id]?.quantity ?? 0) + 1, MAX_QTY) },
    }));

  const setQuantity = (id: number, quantity: number) =>
    setCart((c) => {
      const next = { ...c };
      if (quantity <= 0) delete next[id];
      else next[id] = { ...next[id], quantity: Math.min(quantity, MAX_QTY) };
      return next;
    });

  return (
    <div className="app">
      <div className={`cloudbar ${!info ? "" : online ? info.cloud : "offline"}`} role="status">
        {!info && "Connecting…"}
        {info && online && (
          <>
            Served by <strong>{cloudName(info.cloud)}</strong> · {info.region}
          </>
        )}
        {info && !online && `Reconnecting… last served by ${cloudName(info.cloud)}`}
      </div>

      <header className="topbar">
        <button className="brand" onClick={() => setView({ name: "shop" })}>
          🛒 CloudCart
        </button>
        <nav>
          <button className={view.name === "shop" ? "active" : ""} onClick={() => setView({ name: "shop" })}>
            Shop
          </button>
          <button className={view.name === "orders" ? "active" : ""} onClick={() => setView({ name: "orders" })}>
            My orders
          </button>
          <button className={`cart-btn ${view.name === "cart" ? "active" : ""}`} onClick={() => setView({ name: "cart" })}>
            Cart {count > 0 && <span className="badge">{count}</span>}
          </button>
        </nav>
      </header>

      {switched && (
        <div className="switched" role="status">
          {switched}{" "}
          <button onClick={() => setSwitched("")}>Dismiss</button>
        </div>
      )}

      {info?.read_only && (
        <div className="banner">
          We are running from a backup site right now. You can browse, but checkout is paused for a few minutes.
        </div>
      )}

      <main>
        {view.name === "shop" && <Shop onAdd={addToCart} cart={cart} />}
        {view.name === "cart" && (
          <CartView
            cart={cart}
            readOnly={info?.read_only ?? false}
            setQuantity={setQuantity}
            onPlaced={(order) => {
              setCart({});
              setView({ name: "order", id: order.id });
            }}
          />
        )}
        {view.name === "orders" && <Orders onOpen={(id) => setView({ name: "order", id })} />}
        {view.name === "order" && <OrderDetail id={view.id} />}
      </main>

      <footer className="footer">
        {info && online ? (
          <>
            Served from <strong>{info.cloud}</strong> · {info.region} · v{info.version}
          </>
        ) : (
          "Connecting…"
        )}
      </footer>
    </div>
  );
}

function Shop({ onAdd, cart }: { onAdd: (p: Product) => void; cart: Cart }) {
  const [products, setProducts] = useState<Product[] | null>(null);
  const [categories, setCategories] = useState<string[]>([]);
  const [q, setQ] = useState("");
  const [category, setCategory] = useState("");
  const [error, setError] = useState("");

  useEffect(() => {
    api.categories().then(setCategories).catch(() => setCategories([]));
  }, []);

  useEffect(() => {
    // Small delay so we don't call the API on every key press.
    const timer = setTimeout(() => {
      api
        .products(q.trim(), category)
        .then((p) => {
          setProducts(p);
          setError("");
        })
        .catch((e: Error) => setError(e.message));
    }, 250);
    return () => clearTimeout(timer);
  }, [q, category]);

  return (
    <section>
      <div className="toolbar">
        <input
          className="search"
          placeholder="Search products…"
          value={q}
          maxLength={50}
          onChange={(e) => setQ(e.target.value)}
          aria-label="Search products"
        />
        <div className="chips">
          {["", ...categories].map((c) => (
            <button key={c || "all"} className={`chip ${category === c ? "on" : ""}`} onClick={() => setCategory(c)}>
              {c || "all"}
            </button>
          ))}
        </div>
      </div>

      {error && <p className="error">Could not load products: {error}</p>}
      {!products && !error && <p className="muted">Loading…</p>}
      {products?.length === 0 && <p className="muted">No products match your search.</p>}

      <div className="grid">
        {products?.map((p) => (
          <article key={p.id} className="card">
            <div className="emoji" aria-hidden>
              {p.emoji}
            </div>
            <h3>{p.name}</h3>
            <p className="desc">{p.description}</p>
            <div className="card-foot">
              <span className="price">{formatMoney(p.price_minor, p.currency)}</span>
              <button className="primary" onClick={() => onAdd(p)} disabled={(cart[p.id]?.quantity ?? 0) >= MAX_QTY}>
                {cart[p.id] ? `In cart (${cart[p.id].quantity})` : "Add to cart"}
              </button>
            </div>
          </article>
        ))}
      </div>
    </section>
  );
}

function CartView({
  cart,
  readOnly,
  setQuantity,
  onPlaced,
}: {
  cart: Cart;
  readOnly: boolean;
  setQuantity: (id: number, qty: number) => void;
  onPlaced: (o: Order) => void;
}) {
  const lines = Object.values(cart);
  const [name, setName] = useState(() => load("cloudcart.name", ""));
  const [email, setEmail] = useState(() => load("cloudcart.email", ""));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  // One key per checkout attempt. If the request is retried (double click, network blip),
  // the same key is sent and the server returns the first order instead of creating two.
  const [idempotencyKey, setIdempotencyKey] = useState(() => newKey());

  const total = lines.reduce((sum, l) => sum + l.product.price_minor * l.quantity, 0);
  const currency = lines[0]?.product.currency ?? "INR";

  // If the cart changes, it is a different order, so it needs a new key.
  useEffect(() => setIdempotencyKey(newKey()), [cart]);

  if (lines.length === 0) return <p className="muted">Your cart is empty.</p>;

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError("");
    save("cloudcart.name", name);
    save("cloudcart.email", email);
    try {
      const order = await api.placeOrder(
        {
          customer_name: name,
          customer_email: email,
          items: lines.map((l) => ({ product_id: l.product.id, quantity: l.quantity })),
        },
        idempotencyKey,
      );
      onPlaced(order);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Network problem, please try again.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <section className="cart">
      <h2>Your cart</h2>
      <table>
        <tbody>
          {lines.map(({ product, quantity }) => (
            <tr key={product.id}>
              <td className="emoji-sm">{product.emoji}</td>
              <td>{product.name}</td>
              <td className="qty">
                <button onClick={() => setQuantity(product.id, quantity - 1)} aria-label="Remove one">
                  −
                </button>
                <span>{quantity}</span>
                <button
                  onClick={() => setQuantity(product.id, quantity + 1)}
                  disabled={quantity >= MAX_QTY}
                  aria-label="Add one"
                >
                  +
                </button>
              </td>
              <td className="num">{formatMoney(product.price_minor * quantity, product.currency)}</td>
            </tr>
          ))}
        </tbody>
        <tfoot>
          <tr>
            <td colSpan={3}>Total</td>
            <td className="num">{formatMoney(total, currency)}</td>
          </tr>
        </tfoot>
      </table>

      <form className="checkout" onSubmit={submit}>
        <h3>Checkout</h3>
        <label>
          Name
          <input value={name} onChange={(e) => setName(e.target.value)} required maxLength={100} />
        </label>
        <label>
          Email
          <input type="email" value={email} onChange={(e) => setEmail(e.target.value)} required />
        </label>
        {error && <p className="error">{error}</p>}
        <button className="primary big" disabled={busy || readOnly}>
          {readOnly ? "Checkout paused" : busy ? "Placing order…" : `Place order · ${formatMoney(total, currency)}`}
        </button>
      </form>
    </section>
  );
}

function Orders({ onOpen }: { onOpen: (id: string) => void }) {
  const [email, setEmail] = useState(() => load("cloudcart.email", ""));
  const [orders, setOrders] = useState<Order[] | null>(null);
  const [error, setError] = useState("");

  const search = (e?: FormEvent) => {
    e?.preventDefault();
    if (!email) return;
    api
      .orders(email)
      .then((o) => {
        setOrders(o);
        setError("");
      })
      .catch((err: Error) => setError(err.message));
  };

  useEffect(() => search(), []);

  return (
    <section>
      <h2>My orders</h2>
      <form className="toolbar" onSubmit={search}>
        <input className="search" type="email" placeholder="Email used at checkout" value={email}
          onChange={(e) => setEmail(e.target.value)} required />
        <button className="primary">Show orders</button>
      </form>
      {error && <p className="error">{error}</p>}
      {orders?.length === 0 && <p className="muted">No orders for this email yet.</p>}
      <ul className="order-list">
        {orders?.map((o) => (
          <li key={o.id} onClick={() => onOpen(o.id)}>
            <span>{new Date(o.created_at).toLocaleString()}</span>
            <span>{o.items.reduce((n, i) => n + i.quantity, 0)} items</span>
            <span className="num">{formatMoney(o.total_minor, o.currency)}</span>
            <StatusBadge status={o.status} />
          </li>
        ))}
      </ul>
    </section>
  );
}

function OrderDetail({ id }: { id: string }) {
  const [order, setOrder] = useState<Order | null>(null);
  const [error, setError] = useState("");

  // Poll while the worker is still processing the order.
  useEffect(() => {
    let timer: ReturnType<typeof setTimeout>;
    const poll = () =>
      api
        .order(id)
        .then((o) => {
          setOrder(o);
          if (o.status === "PENDING") timer = setTimeout(poll, 1000);
        })
        .catch((e: Error) => setError(e.message));
    poll();
    return () => clearTimeout(timer);
  }, [id]);

  if (error) return <p className="error">{error}</p>;
  if (!order) return <p className="muted">Loading…</p>;

  return (
    <section className="order">
      <h2>
        Order <code>{order.id.slice(0, 8)}</code> <StatusBadge status={order.status} />
      </h2>
      <p className="muted">
        {order.status === "PENDING" && "Saved. Our worker is processing it — this page updates by itself."}
        {order.status === "CONFIRMED" && `Confirmed at ${new Date(order.confirmed_at!).toLocaleTimeString()}. Thank you, ${order.customer_name}!`}
        {order.status === "FAILED" && "We could not process this order. You have not been charged."}
      </p>
      <table>
        <tbody>
          {order.items.map((i) => (
            <tr key={i.product_id}>
              <td>{i.product_name}</td>
              <td className="num">× {i.quantity}</td>
              <td className="num">{formatMoney(i.line_total_minor, order.currency)}</td>
            </tr>
          ))}
        </tbody>
        <tfoot>
          <tr>
            <td colSpan={2}>Total</td>
            <td className="num">{formatMoney(order.total_minor, order.currency)}</td>
          </tr>
        </tfoot>
      </table>
    </section>
  );
}

function StatusBadge({ status }: { status: Order["status"] }) {
  return <span className={`status ${status.toLowerCase()}`}>{status}</span>;
}
