// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

/** Kept on the device apart from what an adult sees of the same server. */
class ChildCatalog(private val inner: CatalogSource, private val age: Int) : CatalogSource by inner {
    override val owner get() = "${inner.owner}#$age"
    override val parts: List<CatalogSource> get() = if (inner.parts.singleOrNull() === inner) listOf(this) else inner.parts.map { ChildCatalog(it, age) }
}
