// E-Commerce API Server
// Demonstrates cascading failures when CosmosDB is throttled

const express = require('express');
const { CosmosClient } = require('@azure/cosmos');
const { DefaultAzureCredential } = require('@azure/identity');
const Redis = require('ioredis');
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

// Configuration
const PORT = process.env.PORT || 3000;
const COSMOS_ENDPOINT = process.env.COSMOS_ENDPOINT;
const COSMOS_DATABASE = process.env.COSMOS_DATABASE || 'ecommercedb';
const COSMOS_CONTAINER = process.env.COSMOS_CONTAINER || 'products';
const REDIS_HOST = process.env.REDIS_HOST;
const REDIS_KEY = process.env.REDIS_KEY;
const USE_MANAGED_IDENTITY = process.env.USE_MANAGED_IDENTITY === 'true';

// Clients
let cosmosClient;
let cosmosContainer;
let redisClient;

// Initialize CosmosDB
async function initCosmos() {
    if (!COSMOS_ENDPOINT) {
        console.warn('COSMOS_ENDPOINT not set, CosmosDB features disabled');
        return false;
    }

    try {
        if (USE_MANAGED_IDENTITY) {
            console.log('Connecting to CosmosDB with Managed Identity...');
            const credential = new DefaultAzureCredential();
            cosmosClient = new CosmosClient({
                endpoint: COSMOS_ENDPOINT,
                aadCredentials: credential
            });
        } else {
            console.log('Connecting to CosmosDB with key...');
            cosmosClient = new CosmosClient({
                endpoint: COSMOS_ENDPOINT,
                key: process.env.COSMOS_KEY
            });
        }

        const database = cosmosClient.database(COSMOS_DATABASE);
        cosmosContainer = database.container(COSMOS_CONTAINER);
        
        // Test connection
        await cosmosContainer.read();
        console.log('CosmosDB connected successfully');
        return true;
    } catch (error) {
        console.error('CosmosDB connection failed:', error.message);
        return false;
    }
}

// Initialize Redis
async function initRedis() {
    if (!REDIS_HOST) {
        console.warn('REDIS_HOST not set, Redis features disabled');
        return false;
    }

    try {
        redisClient = new Redis({
            host: REDIS_HOST,
            port: 6380,
            password: REDIS_KEY,
            tls: { servername: REDIS_HOST },
            retryDelayOnFailover: 100,
            maxRetriesPerRequest: 3,
            connectTimeout: 10000,
            commandTimeout: 5000
        });

        redisClient.on('error', (err) => {
            console.error('Redis error:', err.message);
        });

        redisClient.on('connect', () => {
            console.log('Redis connected');
        });

        // Test connection
        await redisClient.ping();
        console.log('Redis connected successfully');
        return true;
    } catch (error) {
        console.error('Redis connection failed:', error.message);
        return false;
    }
}

// Middleware to track request timing
app.use((req, res, next) => {
    req.startTime = Date.now();
    res.on('finish', () => {
        const duration = Date.now() - req.startTime;
        console.log(`${req.method} ${req.path} - ${res.statusCode} - ${duration}ms`);
    });
    next();
});

// Health check
app.get('/health', async (req, res) => {
    const health = {
        status: 'healthy',
        timestamp: new Date().toISOString(),
        cosmos: { status: 'unknown' },
        redis: { status: 'unknown' }
    };

    // Check CosmosDB
    if (cosmosContainer) {
        try {
            const start = Date.now();
            await cosmosContainer.read();
            health.cosmos = { status: 'connected', latencyMs: Date.now() - start };
        } catch (error) {
            health.cosmos = { status: 'error', error: error.message };
            health.status = 'degraded';
        }
    } else {
        health.cosmos = { status: 'not configured' };
    }

    // Check Redis
    if (redisClient) {
        try {
            const start = Date.now();
            await redisClient.ping();
            health.redis = { status: 'connected', latencyMs: Date.now() - start };
        } catch (error) {
            health.redis = { status: 'error', error: error.message };
            health.status = 'degraded';
        }
    } else {
        health.redis = { status: 'not configured' };
    }

    res.json(health);
});

// GET /products - List all products (cached in Redis)
app.get('/products', async (req, res) => {
    try {
        // Try Redis cache first
        if (redisClient) {
            try {
                const cached = await redisClient.get('products:all');
                if (cached) {
                    console.log('Products served from cache');
                    return res.json({ source: 'cache', products: JSON.parse(cached) });
                }
            } catch (redisError) {
                console.warn('Redis cache miss:', redisError.message);
            }
        }

        // Fetch from CosmosDB
        if (!cosmosContainer) {
            return res.status(503).json({ error: 'Database not available' });
        }

        const { resources: products } = await cosmosContainer.items
            .query('SELECT * FROM c')
            .fetchAll();

        // Cache in Redis (expire in 60 seconds)
        if (redisClient && products.length > 0) {
            try {
                await redisClient.setex('products:all', 60, JSON.stringify(products));
            } catch (redisError) {
                console.warn('Redis cache set failed:', redisError.message);
            }
        }

        res.json({ source: 'database', products });
    } catch (error) {
        console.error('Error fetching products:', error);
        
        // Check if this is a throttling error (429)
        if (error.code === 429) {
            return res.status(429).json({ 
                error: 'Too many requests', 
                retryAfterMs: error.retryAfterInMs || 1000 
            });
        }
        
        res.status(500).json({ error: error.message });
    }
});

// GET /products/:id - Get single product
app.get('/products/:id', async (req, res) => {
    try {
        const { id } = req.params;
        const category = req.query.category || 'electronics'; // Default category for partition key

        // Try Redis cache first
        if (redisClient) {
            try {
                const cached = await redisClient.get(`product:${id}`);
                if (cached) {
                    return res.json({ source: 'cache', product: JSON.parse(cached) });
                }
            } catch (redisError) {
                console.warn('Redis cache miss:', redisError.message);
            }
        }

        if (!cosmosContainer) {
            return res.status(503).json({ error: 'Database not available' });
        }

        const { resource: product } = await cosmosContainer.item(id, category).read();
        
        if (!product) {
            return res.status(404).json({ error: 'Product not found' });
        }

        // Cache in Redis
        if (redisClient) {
            try {
                await redisClient.setex(`product:${id}`, 300, JSON.stringify(product));
            } catch (redisError) {
                console.warn('Redis cache set failed:', redisError.message);
            }
        }

        res.json({ source: 'database', product });
    } catch (error) {
        console.error('Error fetching product:', error);
        
        if (error.code === 429) {
            return res.status(429).json({ 
                error: 'Too many requests', 
                retryAfterMs: error.retryAfterInMs || 1000 
            });
        }
        
        res.status(500).json({ error: error.message });
    }
});

// POST /cart - Add item to cart (stored in Redis)
app.post('/cart', async (req, res) => {
    try {
        const { sessionId, productId, quantity = 1 } = req.body;
        
        if (!sessionId || !productId) {
            return res.status(400).json({ error: 'sessionId and productId required' });
        }

        if (!redisClient) {
            return res.status(503).json({ error: 'Session storage not available' });
        }

        // Get cart from Redis
        const cartKey = `cart:${sessionId}`;
        let cart = {};
        
        try {
            const cartData = await redisClient.get(cartKey);
            if (cartData) {
                cart = JSON.parse(cartData);
            }
        } catch (error) {
            console.warn('Error reading cart:', error.message);
        }

        // Update cart
        cart[productId] = (cart[productId] || 0) + quantity;

        // Save cart (expire in 1 hour)
        await redisClient.setex(cartKey, 3600, JSON.stringify(cart));

        res.json({ cart, itemCount: Object.values(cart).reduce((a, b) => a + b, 0) });
    } catch (error) {
        console.error('Error updating cart:', error);
        res.status(500).json({ error: error.message });
    }
});

// GET /cart/:sessionId - Get cart
app.get('/cart/:sessionId', async (req, res) => {
    try {
        const { sessionId } = req.params;

        if (!redisClient) {
            return res.status(503).json({ error: 'Session storage not available' });
        }

        const cartData = await redisClient.get(`cart:${sessionId}`);
        const cart = cartData ? JSON.parse(cartData) : {};

        res.json({ cart, itemCount: Object.values(cart).reduce((a, b) => a + b, 0) });
    } catch (error) {
        console.error('Error fetching cart:', error);
        res.status(500).json({ error: error.message });
    }
});

// POST /checkout - Process checkout (the critical path!)
app.post('/checkout', async (req, res) => {
    const startTime = Date.now();
    
    try {
        const { sessionId, paymentInfo } = req.body;
        
        if (!sessionId) {
            return res.status(400).json({ error: 'sessionId required' });
        }

        // Step 1: Get cart from Redis
        let cart = {};
        if (redisClient) {
            const cartData = await redisClient.get(`cart:${sessionId}`);
            cart = cartData ? JSON.parse(cartData) : {};
        }

        if (Object.keys(cart).length === 0) {
            return res.status(400).json({ error: 'Cart is empty' });
        }

        // Step 2: Validate products exist and calculate total (hits CosmosDB!)
        if (!cosmosContainer) {
            return res.status(503).json({ error: 'Database not available' });
        }

        let total = 0;
        const orderItems = [];

        for (const [productId, quantity] of Object.entries(cart)) {
            // This is where throttling causes cascade!
            // Each product lookup hits CosmosDB
            const { resources } = await cosmosContainer.items
                .query({
                    query: 'SELECT * FROM c WHERE c.id = @id',
                    parameters: [{ name: '@id', value: productId }]
                })
                .fetchAll();

            if (resources.length > 0) {
                const product = resources[0];
                orderItems.push({
                    productId,
                    name: product.name,
                    price: product.price,
                    quantity
                });
                total += product.price * quantity;
            }
        }

        // Step 3: Create order in CosmosDB
        const order = {
            id: uuidv4(),
            category: 'orders', // Partition key
            sessionId,
            items: orderItems,
            total,
            status: 'completed',
            createdAt: new Date().toISOString()
        };

        // Try to store the order (this also hits CosmosDB)
        try {
            await cosmosContainer.items.create(order);
        } catch (error) {
            if (error.code === 429) {
                // Throttled! Return 429 to indicate overload
                return res.status(429).json({
                    error: 'Service is currently overloaded, please retry',
                    retryAfterMs: error.retryAfterInMs || 1000
                });
            }
            throw error;
        }

        // Step 4: Clear cart from Redis
        if (redisClient) {
            await redisClient.del(`cart:${sessionId}`);
        }

        const duration = Date.now() - startTime;
        console.log(`Checkout completed in ${duration}ms`);

        res.json({
            success: true,
            orderId: order.id,
            total,
            itemCount: orderItems.length,
            processingTimeMs: duration
        });
    } catch (error) {
        console.error('Checkout error:', error);
        
        if (error.code === 429) {
            return res.status(429).json({ 
                error: 'Too many requests - database throttled', 
                retryAfterMs: error.retryAfterInMs || 1000 
            });
        }
        
        res.status(500).json({ 
            error: error.message,
            processingTimeMs: Date.now() - startTime
        });
    }
});

// Seed data endpoint (for initial setup)
app.post('/seed', async (req, res) => {
    if (!cosmosContainer) {
        return res.status(503).json({ error: 'Database not available' });
    }

    const products = [
        { id: '1', category: 'electronics', name: 'Laptop Pro', price: 1299.99, stock: 50 },
        { id: '2', category: 'electronics', name: 'Smartphone X', price: 899.99, stock: 100 },
        { id: '3', category: 'electronics', name: 'Wireless Earbuds', price: 149.99, stock: 200 },
        { id: '4', category: 'electronics', name: 'Tablet Ultra', price: 699.99, stock: 75 },
        { id: '5', category: 'clothing', name: 'Premium T-Shirt', price: 39.99, stock: 300 },
        { id: '6', category: 'clothing', name: 'Designer Jeans', price: 89.99, stock: 150 },
        { id: '7', category: 'clothing', name: 'Running Shoes', price: 129.99, stock: 100 },
        { id: '8', category: 'home', name: 'Smart Lamp', price: 59.99, stock: 200 },
        { id: '9', category: 'home', name: 'Coffee Maker', price: 79.99, stock: 80 },
        { id: '10', category: 'home', name: 'Air Purifier', price: 199.99, stock: 60 }
    ];

    const results = [];
    for (const product of products) {
        try {
            await cosmosContainer.items.upsert(product);
            results.push({ id: product.id, status: 'created' });
        } catch (error) {
            results.push({ id: product.id, status: 'error', error: error.message });
        }
    }

    res.json({ seeded: results });
});

// STRESS TEST endpoint - bypasses cache, directly hits CosmosDB multiple times
// This is used to demonstrate throttling behavior when RUs are low
app.get('/stress', async (req, res) => {
    const startTime = Date.now();
    const iterations = parseInt(req.query.n) || 10;
    
    if (!cosmosContainer) {
        return res.status(503).json({ error: 'Database not available' });
    }

    const results = [];
    let throttled = 0;

    for (let i = 0; i < iterations; i++) {
        try {
            // Each query costs 3-5 RUs
            const { resources } = await cosmosContainer.items
                .query({
                    query: 'SELECT * FROM c WHERE c.category = @category',
                    parameters: [{ name: '@category', value: ['electronics', 'clothing', 'home'][i % 3] }]
                })
                .fetchAll();
            results.push({ iteration: i, count: resources.length });
        } catch (error) {
            if (error.code === 429) {
                throttled++;
                results.push({ iteration: i, error: 'throttled', retryAfterMs: error.retryAfterInMs });
            } else {
                results.push({ iteration: i, error: error.message });
            }
        }
    }

    const duration = Date.now() - startTime;
    
    if (throttled > 0) {
        return res.status(429).json({
            message: 'Throttling detected!',
            iterations,
            throttled,
            durationMs: duration,
            results
        });
    }

    res.json({
        message: 'Stress test complete',
        iterations,
        throttled,
        durationMs: duration,
        results
    });
});

// HEAVY STRESS TEST - uses writes which cost 10-15 RU each (much more expensive than reads)
// This endpoint creates and deletes temp documents to consume RUs rapidly
app.get('/stress-heavy', async (req, res) => {
    const startTime = Date.now();
    const iterations = parseInt(req.query.n) || 10;
    
    if (!cosmosContainer) {
        return res.status(503).json({ error: 'Database not available' });
    }

    const results = [];
    let throttled = 0;
    let slowRequests = 0;
    const createdDocs = [];

    for (let i = 0; i < iterations; i++) {
        const iterStart = Date.now();
        try {
            // Create a temp document (costs ~10 RUs for write)
            const tempDoc = {
                id: `stress-${Date.now()}-${i}`,
                category: 'stress-test',
                timestamp: new Date().toISOString(),
                data: 'x'.repeat(1000) // 1KB payload increases RU cost
            };
            
            const { resource, statusCode, headers } = await cosmosContainer.items.create(tempDoc);
            const ruCharge = headers['x-ms-request-charge'] || 0;
            createdDocs.push({ id: tempDoc.id, category: 'stress-test' });
            
            const iterDuration = Date.now() - iterStart;
            if (iterDuration > 100) slowRequests++;
            
            results.push({ 
                iteration: i, 
                action: 'create',
                ruCharge: parseFloat(ruCharge),
                durationMs: iterDuration
            });
        } catch (error) {
            if (error.code === 429) {
                throttled++;
                results.push({ 
                    iteration: i, 
                    error: 'throttled', 
                    retryAfterMs: error.retryAfterInMs 
                });
            } else {
                results.push({ iteration: i, error: error.message });
            }
        }
    }

    // Cleanup: delete created documents
    let cleanupErrors = 0;
    for (const doc of createdDocs) {
        try {
            await cosmosContainer.item(doc.id, doc.category).delete();
        } catch (e) {
            cleanupErrors++;
        }
    }

    const duration = Date.now() - startTime;
    const totalRUs = results.reduce((sum, r) => sum + (r.ruCharge || 0), 0);
    
    const response = {
        message: throttled > 0 ? 'Throttling detected!' : 'Stress test complete',
        iterations,
        throttled,
        slowRequests,
        totalRUs: Math.round(totalRUs),
        avgRUPerRequest: Math.round(totalRUs / iterations * 100) / 100,
        durationMs: duration,
        cleanedUp: createdDocs.length - cleanupErrors,
        results: results.slice(0, 20) // Only return first 20 for brevity
    };

    if (throttled > 0) {
        return res.status(429).json(response);
    }

    res.json(response);
});

// Error handling middleware
app.use((err, req, res, next) => {
    console.error('Unhandled error:', err);
    res.status(500).json({ error: 'Internal server error' });
});

// Start server
async function start() {
    console.log('Starting E-Commerce API...');
    console.log(`Environment: COSMOS_ENDPOINT=${COSMOS_ENDPOINT ? 'set' : 'not set'}`);
    console.log(`Environment: REDIS_HOST=${REDIS_HOST ? 'set' : 'not set'}`);
    console.log(`Environment: USE_MANAGED_IDENTITY=${USE_MANAGED_IDENTITY}`);

    await initCosmos();
    await initRedis();

    app.listen(PORT, () => {
        console.log(`API server running on port ${PORT}`);
    });
}

start().catch(console.error);
