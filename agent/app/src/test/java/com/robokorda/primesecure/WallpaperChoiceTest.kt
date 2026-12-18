package com.robokorda.primesecure

import org.junit.Assert.*
import org.junit.Test

class WallpaperChoiceTest {
    private val items = listOf("n1" to "resource", "w1" to "wallpaper", "w2" to "wallpaper")

    @Test fun pickedWallpaperIsFoundWhenChoicesAreAllowed() {
        assertEquals(1, WallpaperChoice.index(true, items, "w1"))
        assertEquals(2, WallpaperChoice.index(true, items, "w2"))
    }

    @Test fun fixedSchoolWallpaperOrUnknownItemsWin() {
        assertNull("school turned wallpaper choices off", WallpaperChoice.index(false, items, "w1"))
        assertNull("not a wallpaper", WallpaperChoice.index(true, items, "n1"))
        assertNull("no longer in the catalogue", WallpaperChoice.index(true, items, "gone"))
        assertNull(WallpaperChoice.index(true, emptyList(), "w1"))
    }
}
