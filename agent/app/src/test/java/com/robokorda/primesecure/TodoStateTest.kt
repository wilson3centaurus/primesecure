package com.robokorda.primesecure

import org.junit.Assert.*
import org.junit.Test

class TodoStateTest {
    @Test fun keepsKnownTasksOnceInOrder() {
        assertEquals(listOf("about", "help", "theme"), TodoState.cleanTicked(listOf("about", "help", "about", "theme")))
    }

    @Test fun dropsUnknownOrHostileIds() {
        assertEquals(listOf("friends"), TodoState.cleanTicked(listOf("", "<script>", "friends", "profile2", "x".repeat(5000))))
        assertTrue(TodoState.cleanTicked(emptyList()).isEmpty())
    }

    @Test fun showHideIsOnlyABoolean() {
        assertEquals(true, TodoState.cleanCollapsed(true))
        assertEquals(false, TodoState.cleanCollapsed(false))
        assertNull("not chosen yet", TodoState.cleanCollapsed(null))
        assertNull(TodoState.cleanCollapsed("true"))
        assertNull(TodoState.cleanCollapsed(1))
    }
}
