/** @type {import('next').NextConfig} */
const isGitHubPages = process.env.NODE_ENV === "production";
const basePath = isGitHubPages ? "/PUBians" : "";

const nextConfig = {
  output: "export",
  basePath,
  assetPrefix: basePath,
  trailingSlash: true,
  images: {
    unoptimized: true,
  },
};

module.exports = nextConfig;
