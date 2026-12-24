/** @type {import('next').NextConfig} */
const nextConfig = {
  output: "export",
  basePath: "/PUBians",
  assetPrefix: "/PUBians",
  trailingSlash: true,
  images: {
    unoptimized: true,
  },
};

module.exports = nextConfig;
