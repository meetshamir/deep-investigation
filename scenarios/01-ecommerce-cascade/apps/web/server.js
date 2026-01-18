// E-Commerce Web Frontend Server
// Provides UI and proxies requests to API

const express = require('express');
const cookieParser = require('cookie-parser');
const { v4: uuidv4 } = require('uuid');

// Initialize Application Insights (must be first)
const appInsights = require('applicationinsights');
if (process.env.APPLICATIONINSIGHTS_CONNECTION_STRING) {
    appInsights.setup(process.env.APPLICATIONINSIGHTS_CONNECTION_STRING)
        .setAutoDependencyCorrelation(true)
        .setAutoCollectRequests(true)
        .setAutoCollectPerformance(true)
        .setAutoCollectExceptions(true)
        .setAutoCollectDependencies(true)
        .setAutoCollectConsole(true)
        .start();
    console.log('Application Insights initialized');
}

const app = express();
app.use(express.json());
app.use(express.urlencoded({ extended: true }));
app.use(cookieParser());

// Configuration
const PORT = process.env.PORT || 3000;
const API_URL = process.env.API_URL || 'http://localhost:3001';

// Helper to make API calls
async function apiCall(path, options = {}) {
    const url = `${API_URL}${path}`;
    const start = Date.now();
    
    try {
        const response = await fetch(url, {
            ...options,
            headers: {
                'Content-Type': 'application/json',
                ...options.headers
            }
        });
        
        const duration = Date.now() - start;
        const data = await response.json();
        
        return { 
            ok: response.ok, 
            status: response.status, 
            data, 
            duration 
        };
    } catch (error) {
        const duration = Date.now() - start;
        console.error(`API call to ${path} failed after ${duration}ms:`, error.message);
        return { 
            ok: false, 
            status: 500, 
            data: { error: error.message }, 
            duration 
        };
    }
}

// HTML Template
function renderPage(title, content, sessionId, cartCount = 0) {
    return `
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>${title} - SRE Demo Store</title>
    <style>
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body { 
            font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Oxygen, Ubuntu, sans-serif;
            background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
            min-height: 100vh;
            padding: 20px;
        }
        .container { max-width: 1200px; margin: 0 auto; }
        header {
            background: white;
            padding: 20px;
            border-radius: 12px;
            margin-bottom: 20px;
            display: flex;
            justify-content: space-between;
            align-items: center;
            box-shadow: 0 4px 6px rgba(0,0,0,0.1);
        }
        header h1 { color: #333; font-size: 1.5rem; }
        header a { 
            color: #667eea; 
            text-decoration: none;
            margin-left: 20px;
            font-weight: 500;
        }
        header a:hover { text-decoration: underline; }
        .cart-badge {
            background: #667eea;
            color: white;
            padding: 4px 12px;
            border-radius: 20px;
            font-size: 0.9rem;
        }
        .content {
            background: white;
            padding: 30px;
            border-radius: 12px;
            box-shadow: 0 4px 6px rgba(0,0,0,0.1);
        }
        .products {
            display: grid;
            grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
            gap: 20px;
        }
        .product {
            border: 1px solid #e0e0e0;
            border-radius: 8px;
            padding: 20px;
            transition: transform 0.2s, box-shadow 0.2s;
        }
        .product:hover {
            transform: translateY(-4px);
            box-shadow: 0 8px 16px rgba(0,0,0,0.1);
        }
        .product h3 { margin-bottom: 10px; color: #333; }
        .product .price { 
            font-size: 1.4rem; 
            color: #667eea; 
            font-weight: bold;
            margin-bottom: 10px;
        }
        .product .category {
            display: inline-block;
            background: #f0f0f0;
            padding: 4px 12px;
            border-radius: 20px;
            font-size: 0.8rem;
            color: #666;
            margin-bottom: 15px;
        }
        .btn {
            display: inline-block;
            background: #667eea;
            color: white;
            padding: 10px 20px;
            border: none;
            border-radius: 6px;
            cursor: pointer;
            font-size: 1rem;
            text-decoration: none;
            transition: background 0.2s;
        }
        .btn:hover { background: #5a6fd6; }
        .btn-success { background: #10b981; }
        .btn-success:hover { background: #059669; }
        .btn-danger { background: #ef4444; }
        .btn-danger:hover { background: #dc2626; }
        .alert {
            padding: 15px 20px;
            border-radius: 8px;
            margin-bottom: 20px;
        }
        .alert-success { background: #d1fae5; color: #065f46; }
        .alert-error { background: #fee2e2; color: #991b1b; }
        .alert-warning { background: #fef3c7; color: #92400e; }
        .cart-table {
            width: 100%;
            border-collapse: collapse;
            margin-bottom: 20px;
        }
        .cart-table th, .cart-table td {
            padding: 12px;
            text-align: left;
            border-bottom: 1px solid #e0e0e0;
        }
        .cart-table th { background: #f9fafb; }
        .total-row { font-size: 1.2rem; font-weight: bold; }
        .metrics {
            background: #f9fafb;
            padding: 15px;
            border-radius: 8px;
            margin-top: 20px;
            font-family: monospace;
            font-size: 0.9rem;
        }
        .metrics h4 { margin-bottom: 10px; color: #666; }
        .metric { display: inline-block; margin-right: 20px; }
        .metric-value { color: #667eea; font-weight: bold; }
        .status-ok { color: #10b981; }
        .status-slow { color: #f59e0b; }
        .status-error { color: #ef4444; }
    </style>
</head>
<body>
    <div class="container">
        <header>
            <h1>🛒 SRE Demo Store</h1>
            <nav>
                <a href="/">Products</a>
                <a href="/cart">Cart <span class="cart-badge">${cartCount}</span></a>
                <a href="/health">Health</a>
            </nav>
        </header>
        <div class="content">
            ${content}
        </div>
    </div>
</body>
</html>
`;
}

// Middleware to get/create session
app.use((req, res, next) => {
    req.sessionId = req.cookies?.sessionId || req.query.sessionId || uuidv4();
    res.cookie('sessionId', req.sessionId, { maxAge: 3600000 });
    next();
});

// Middleware to track timing
app.use((req, res, next) => {
    req.startTime = Date.now();
    req.metrics = {};
    next();
});

// Home page - Product listing
app.get('/', async (req, res) => {
    const result = await apiCall('/products');
    req.metrics.productsApi = result.duration;
    
    // Get cart count
    const cartResult = await apiCall(`/cart/${req.sessionId}`);
    req.metrics.cartApi = cartResult.duration;
    const cartCount = cartResult.ok ? cartResult.data.itemCount : 0;

    let content = '';
    
    if (!result.ok) {
        const statusClass = result.status === 429 ? 'status-slow' : 'status-error';
        content = `
            <div class="alert alert-error">
                <strong>Error loading products:</strong> ${result.data.error || 'API unavailable'}
                ${result.status === 429 ? '<br>The system is experiencing high load. Please try again.' : ''}
            </div>
        `;
    } else {
        const products = result.data.products || [];
        const source = result.data.source;
        
        content = `
            <h2>Products</h2>
            <p style="margin-bottom: 20px; color: #666;">
                Loaded ${products.length} products from ${source} 
            </p>
            <div class="products">
                ${products.map(p => `
                    <div class="product">
                        <h3>${p.name}</h3>
                        <span class="category">${p.category}</span>
                        <div class="price">$${p.price.toFixed(2)}</div>
                        <form action="/cart/add" method="POST" style="display:inline;">
                            <input type="hidden" name="productId" value="${p.id}">
                            <input type="hidden" name="sessionId" value="${req.sessionId}">
                            <button type="submit" class="btn">Add to Cart</button>
                        </form>
                    </div>
                `).join('')}
            </div>
        `;
    }

    // Add metrics
    const totalTime = Date.now() - req.startTime;
    const statusClass = totalTime < 500 ? 'status-ok' : totalTime < 2000 ? 'status-slow' : 'status-error';
    
    content += `
        <div class="metrics">
            <h4>Request Metrics</h4>
            <span class="metric">Total: <span class="metric-value ${statusClass}">${totalTime}ms</span></span>
            <span class="metric">Products API: <span class="metric-value">${req.metrics.productsApi}ms</span></span>
            <span class="metric">Cart API: <span class="metric-value">${req.metrics.cartApi}ms</span></span>
            <span class="metric">Source: <span class="metric-value">${result.data?.source || 'N/A'}</span></span>
        </div>
    `;

    res.send(renderPage('Products', content, req.sessionId, cartCount));
});

// Add to cart
app.post('/cart/add', async (req, res) => {
    const { productId, sessionId } = req.body;
    
    await apiCall('/cart', {
        method: 'POST',
        body: JSON.stringify({ sessionId, productId, quantity: 1 })
    });

    res.redirect('/');
});

// Cart page
app.get('/cart', async (req, res) => {
    const cartResult = await apiCall(`/cart/${req.sessionId}`);
    req.metrics.cartApi = cartResult.duration;
    
    let content = '';
    
    if (!cartResult.ok) {
        content = `<div class="alert alert-error">Error loading cart: ${cartResult.data.error}</div>`;
    } else {
        const cart = cartResult.data.cart || {};
        const cartItems = Object.entries(cart);
        
        if (cartItems.length === 0) {
            content = `
                <h2>Your Cart</h2>
                <p style="margin: 40px 0; text-align: center; color: #666;">Your cart is empty.</p>
                <a href="/" class="btn">Continue Shopping</a>
            `;
        } else {
            // Fetch product details for cart items
            const productsResult = await apiCall('/products');
            req.metrics.productsApi = productsResult.duration;
            
            const products = productsResult.ok ? productsResult.data.products : [];
            const productMap = Object.fromEntries(products.map(p => [p.id, p]));
            
            let total = 0;
            const rows = cartItems.map(([productId, quantity]) => {
                const product = productMap[productId] || { name: 'Unknown', price: 0 };
                const itemTotal = product.price * quantity;
                total += itemTotal;
                return `
                    <tr>
                        <td>${product.name}</td>
                        <td>$${product.price.toFixed(2)}</td>
                        <td>${quantity}</td>
                        <td>$${itemTotal.toFixed(2)}</td>
                    </tr>
                `;
            }).join('');
            
            content = `
                <h2>Your Cart</h2>
                <table class="cart-table">
                    <thead>
                        <tr>
                            <th>Product</th>
                            <th>Price</th>
                            <th>Quantity</th>
                            <th>Total</th>
                        </tr>
                    </thead>
                    <tbody>
                        ${rows}
                        <tr class="total-row">
                            <td colspan="3">Total</td>
                            <td>$${total.toFixed(2)}</td>
                        </tr>
                    </tbody>
                </table>
                <form action="/checkout" method="POST" style="display:inline;">
                    <input type="hidden" name="sessionId" value="${req.sessionId}">
                    <button type="submit" class="btn btn-success">Proceed to Checkout</button>
                </form>
                <a href="/" class="btn" style="margin-left: 10px;">Continue Shopping</a>
            `;
        }
    }

    // Add metrics
    const totalTime = Date.now() - req.startTime;
    const statusClass = totalTime < 500 ? 'status-ok' : totalTime < 2000 ? 'status-slow' : 'status-error';
    
    content += `
        <div class="metrics">
            <h4>Request Metrics</h4>
            <span class="metric">Total: <span class="metric-value ${statusClass}">${totalTime}ms</span></span>
            <span class="metric">Cart API: <span class="metric-value">${req.metrics.cartApi}ms</span></span>
            ${req.metrics.productsApi ? `<span class="metric">Products API: <span class="metric-value">${req.metrics.productsApi}ms</span></span>` : ''}
        </div>
    `;

    res.send(renderPage('Cart', content, req.sessionId, cartResult.data?.itemCount || 0));
});

// Checkout
app.post('/checkout', async (req, res) => {
    const { sessionId } = req.body;
    
    const result = await apiCall('/checkout', {
        method: 'POST',
        body: JSON.stringify({ sessionId })
    });
    
    req.metrics.checkoutApi = result.duration;
    
    let content = '';
    
    if (!result.ok) {
        const isThrottled = result.status === 429;
        content = `
            <div class="alert ${isThrottled ? 'alert-warning' : 'alert-error'}">
                <strong>${isThrottled ? '⚠️ Checkout Delayed' : '❌ Checkout Failed'}</strong><br>
                ${result.data.error || 'Unknown error'}
                ${isThrottled ? `<br><br>The system is experiencing high load. Please wait and try again.` : ''}
            </div>
            <a href="/cart" class="btn">Back to Cart</a>
        `;
    } else {
        content = `
            <div class="alert alert-success">
                <strong>✅ Order Confirmed!</strong><br>
                Order ID: ${result.data.orderId}<br>
                Total: $${result.data.total.toFixed(2)}<br>
                Items: ${result.data.itemCount}
            </div>
            <a href="/" class="btn btn-success">Continue Shopping</a>
        `;
    }

    // Add metrics
    const totalTime = Date.now() - req.startTime;
    const statusClass = totalTime < 1000 ? 'status-ok' : totalTime < 5000 ? 'status-slow' : 'status-error';
    
    content += `
        <div class="metrics">
            <h4>Request Metrics</h4>
            <span class="metric">Total: <span class="metric-value ${statusClass}">${totalTime}ms</span></span>
            <span class="metric">Checkout API: <span class="metric-value">${req.metrics.checkoutApi}ms</span></span>
            ${result.ok ? `<span class="metric">Backend Processing: <span class="metric-value">${result.data.processingTimeMs}ms</span></span>` : ''}
        </div>
    `;

    res.send(renderPage('Checkout', content, sessionId, 0));
});

// Health page
app.get('/health', async (req, res) => {
    const apiHealth = await apiCall('/health');
    req.metrics.healthApi = apiHealth.duration;
    
    const apiData = apiHealth.ok ? apiHealth.data : { status: 'unreachable', error: apiHealth.data?.error };
    
    const statusBadge = (status) => {
        const colors = {
            healthy: 'status-ok',
            connected: 'status-ok',
            degraded: 'status-slow',
            error: 'status-error',
            unreachable: 'status-error'
        };
        return `<span class="${colors[status] || 'status-slow'}">${status}</span>`;
    };

    const content = `
        <h2>System Health</h2>
        
        <h3 style="margin: 20px 0 10px;">Web Frontend</h3>
        <table class="cart-table">
            <tr><td>Status</td><td>${statusBadge('healthy')}</td></tr>
            <tr><td>Uptime</td><td>${process.uptime().toFixed(0)}s</td></tr>
        </table>

        <h3 style="margin: 20px 0 10px;">API Backend</h3>
        <table class="cart-table">
            <tr><td>Status</td><td>${statusBadge(apiData.status)}</td></tr>
            <tr><td>Response Time</td><td>${apiHealth.duration}ms</td></tr>
        </table>

        <h3 style="margin: 20px 0 10px;">CosmosDB</h3>
        <table class="cart-table">
            <tr><td>Status</td><td>${statusBadge(apiData.cosmos?.status)}</td></tr>
            <tr><td>Latency</td><td>${apiData.cosmos?.latencyMs || 'N/A'}ms</td></tr>
            ${apiData.cosmos?.error ? `<tr><td>Error</td><td class="status-error">${apiData.cosmos.error}</td></tr>` : ''}
        </table>

        <h3 style="margin: 20px 0 10px;">Redis Cache</h3>
        <table class="cart-table">
            <tr><td>Status</td><td>${statusBadge(apiData.redis?.status)}</td></tr>
            <tr><td>Latency</td><td>${apiData.redis?.latencyMs || 'N/A'}ms</td></tr>
            ${apiData.redis?.error ? `<tr><td>Error</td><td class="status-error">${apiData.redis.error}</td></tr>` : ''}
        </table>

        <div class="metrics">
            <h4>Health Check Metrics</h4>
            <span class="metric">Total: <span class="metric-value">${Date.now() - req.startTime}ms</span></span>
            <span class="metric">API Call: <span class="metric-value">${req.metrics.healthApi}ms</span></span>
        </div>
    `;

    res.send(renderPage('System Health', content, req.sessionId, 0));
});

// API health endpoint (for container health checks)
app.get('/api/health', (req, res) => {
    res.json({ status: 'healthy', timestamp: new Date().toISOString() });
});

// Proxy API endpoints for AJAX calls from frontend
app.get('/api/products', async (req, res) => {
    const result = await apiCall('/products');
    res.status(result.status).json(result.data);
});

app.get('/api/cart', async (req, res) => {
    const sessionId = req.sessionId;
    const result = await apiCall(`/cart/${sessionId}`);
    res.status(result.status).json(result.data);
});

app.post('/api/cart', async (req, res) => {
    const result = await apiCall('/cart', {
        method: 'POST',
        body: JSON.stringify({ ...req.body, sessionId: req.sessionId })
    });
    res.status(result.status).json(result.data);
});

app.post('/api/checkout', async (req, res) => {
    const result = await apiCall('/checkout', {
        method: 'POST',
        body: JSON.stringify({ sessionId: req.sessionId })
    });
    res.status(result.status).json(result.data);
});

// Start server
app.listen(PORT, () => {
    console.log(`Web server running on port ${PORT}`);
    console.log(`API URL: ${API_URL}`);
});
