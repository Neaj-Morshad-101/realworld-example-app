module.exports = {
  development: {
    username: process.env.DB_USER,
    password: process.env.DB_PASSWORD,
    database: process.env.DB_DATABASE,
    host: process.env.DB_HOST ?? "127.0.0.1",
    dialect: "postgres",
  },
  test: {
    username: process.env.DB_USER ?? "postgres",
    password: process.env.DB_PASSWORD ?? null,
    database: process.env.DB_DATABASE ?? "database_test",
    host: process.env.DB_HOST ?? "127.0.0.1",
    port: process.env.DB_PORT,
    dialect: "postgres",
    logging: false,
  },
  production: {
    username: process.env.DB_USER,
    password: process.env.DB_PASSWORD,
    database: process.env.DB_DATABASE,
    host: process.env.DB_HOST ?? "127.0.0.1",
    port: process.env.DB_PORT,
    dialect: "postgres",
    logging: false,
  },
};
